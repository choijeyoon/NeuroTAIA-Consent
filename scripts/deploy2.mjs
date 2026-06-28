import { createWalletClient, createPublicClient, http } from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { polygon } from 'viem/chains';
import { readFileSync, writeFileSync } from 'fs';

const account = privateKeyToAccount(process.env.PRIVATE_KEY);

const transport = http(process.env.POLYGON_RPC_URL);const walletClient = createWalletClient({ account, chain: polygon, transport });
const publicClient = createPublicClient({ chain: polygon, transport });

function getArtifact(name) {
  const path = './artifacts/contracts/' + name + '.sol/' + name + '.json';
  const artifact = JSON.parse(readFileSync(path, 'utf8'));
  return {
    abi: artifact.abi,
    bytecode: artifact.bytecode.startsWith('0x') ? artifact.bytecode : '0x' + artifact.bytecode,
  };
}

async function deploy() {
  console.log('Deployer:', account.address);
  const balance = await publicClient.getBalance({ address: account.address });
  console.log('Balance:', Number(balance) / 1e18, 'POL');

  const gasPrice = await publicClient.getGasPrice();
  const nonce = await publicClient.getTransactionCount({ address: account.address });
  console.log('Current nonce:', nonce);
  console.log('\n--- Deploying MockNTSToken ---');
  const token = getArtifact('MockNTSToken');
  
  const tokenHash = await walletClient.deployContract({ abi: token.abi, bytecode: token.bytecode, account, gasPrice, nonce });
  console.log('Token tx hash:', tokenHash);
  console.log('Waiting (up to 120s)...');
  const tokenReceipt = await publicClient.waitForTransactionReceipt({ hash: tokenHash, timeout: 120000 });
  console.log('Token address:', tokenReceipt.contractAddress);
  console.log('Token gas used:', tokenReceipt.gasUsed.toString());

  console.log('\n--- Deploying NeuroTyonConsent ---');
  const consent = getArtifact('NeuroTyonConsent');
  const consentHash = await walletClient.deployContract({ abi: consent.abi, bytecode: consent.bytecode, args: [tokenReceipt.contractAddress], account, gasPrice, nonce: nonce + 1 });
  console.log('Consent tx hash:', consentHash);
  console.log('Waiting (up to 120s)...');
  const consentReceipt = await publicClient.waitForTransactionReceipt({ hash: consentHash, timeout: 120000 });
  console.log('Consent address:', consentReceipt.contractAddress);
  console.log('Consent gas used:', consentReceipt.gasUsed.toString());
  console.log('Block:', consentReceipt.blockNumber.toString());

  const result = {
    network: 'Polygon PoS Mainnet (Chain ID: 137)',
    deployer: account.address,
    timestamp: new Date().toISOString(),
    gasPriceGwei: '50.00',
    token: {
      address: tokenReceipt.contractAddress,
      txHash: tokenHash,
      gasUsed: tokenReceipt.gasUsed.toString()
    },
    consent: {
      address: consentReceipt.contractAddress,
      txHash: consentHash,
      gasUsed: consentReceipt.gasUsed.toString(),
      blockNumber: consentReceipt.blockNumber.toString()
    }
  };
  writeFileSync('deployment.json', JSON.stringify(result, null, 2));
  console.log('\nSaved to deployment.json');
  console.log('Verify: https://polygonscan.com/address/' + consentReceipt.contractAddress);
}

deploy().catch(console.error);

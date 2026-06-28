import { createWalletClient, createPublicClient, http } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { polygon } from "viem/chains";
import { readFileSync, writeFileSync } from "fs";

const account = privateKeyToAccount(process.env.PRIVATE_KEY);

const transport = http("https://polygon-bor-rpc.publicnode.com");
const walletClient = createWalletClient({ account, chain: polygon, transport });
const publicClient = createPublicClient({ chain: polygon, transport });

function getArtifact(name) {
  const path = `./artifacts/contracts/${name}.sol/${name}.json`;
  const artifact = JSON.parse(readFileSync(path, "utf8"));
  return {
    abi: artifact.abi,
    bytecode: artifact.bytecode.startsWith("0x") ? artifact.bytecode : `0x${artifact.bytecode}`,
  };
}

async function deploy() {
  console.log("Deployer:", account.address);
  const balance = await publicClient.getBalance({ address: account.address });
  console.log("Balance:", Number(balance) / 1e18, "POL");

  const gasPrice = await publicClient.getGasPrice();
  console.log("Current gas price:", gasPrice.toString(), "wei");
  console.log("Gas price (Gwei):", Number(gasPrice) / 1e9);

  console.log("\n--- Deploying MockNTSToken ---");
  const token = getArtifact("MockNTSToken");
  const tokenHash = await walletClient.deployContract({
    abi: token.abi,
    bytecode: token.bytecode,
    account,
    gasPrice,
  });
  console.log("Token tx hash:", tokenHash);
  const tokenReceipt = await publicClient.waitForTransactionReceipt({ hash: tokenHash });
  const tokenGasCost = Number(tokenReceipt.gasUsed * tokenReceipt.effectiveGasPrice) / 1e18;
  console.log("Token address:", tokenReceipt.contractAddress);
  console.log("Token gas used:", tokenReceipt.gasUsed.toString());
  console.log("Token cost:", tokenGasCost.toFixed(6), "POL");

  console.log("\n--- Deploying NeuroTyonConsent ---");
  const consent = getArtifact("NeuroTyonConsent");
  const consentHash = await walletClient.deployContract({
    abi: consent.abi,
    bytecode: consent.bytecode,
    args: [tokenReceipt.contractAddress],
    account,
    gasPrice,
  });
  console.log("Consent tx hash:", consentHash);
  const consentReceipt = await publicClient.waitForTransactionReceipt({ hash: consentHash });
  const consentGasCost = Number(consentReceipt.gasUsed * consentReceipt.effectiveGasPrice) / 1e18;
  console.log("Consent address:", consentReceipt.contractAddress);
  console.log("Consent gas used:", consentReceipt.gasUsed.toString());
  console.log("Consent cost:", consentGasCost.toFixed(6), "POL");
  console.log("Block number:", consentReceipt.blockNumber.toString());

  const totalCost = tokenGasCost + consentGasCost;
  console.log("\n--- Summary ---");
  console.log("Total deployment cost:", totalCost.toFixed(6), "POL");

  const result = {
    network: "Polygon PoS Mainnet (Chain ID: 137)",
    deployer: account.address,
    timestamp: new Date().toISOString(),
    gasPrice: gasPrice.toString(),
    gasPriceGwei: (Number(gasPrice) / 1e9).toFixed(2),
    token: {
      address: tokenReceipt.contractAddress,
      txHash: tokenHash,
      gasUsed: tokenReceipt.gasUsed.toString(),
      costPOL: tokenGasCost.toFixed(6),
    },
    consent: {
      address: consentReceipt.contractAddress,
      txHash: consentHash,
      gasUsed: consentReceipt.gasUsed.toString(),
      costPOL: consentGasCost.toFixed(6),
      blockNumber: consentReceipt.blockNumber.toString(),
    },
    totalCostPOL: totalCost.toFixed(6),
  };
  writeFileSync("deployment.json", JSON.stringify(result, null, 2));
  console.log("\nSaved to deployment.json");
  console.log("Verify at: https://polygonscan.com/address/" + consentReceipt.contractAddress);
}

deploy().catch(console.error);
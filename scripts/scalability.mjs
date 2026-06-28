import { createWalletClient, createPublicClient, http } from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { polygon } from 'viem/chains';
import { readFileSync, writeFileSync } from 'fs';

const account = privateKeyToAccount(process.env.PRIVATE_KEY);
const transport = http(process.env.POLYGON_RPC_URL);
const walletClient = createWalletClient({ account, chain: polygon, transport });
const publicClient = createPublicClient({ chain: polygon, transport });

const CONSENT_ADDRESS = '0x05627f831f1cd72ed33a3b43ac4be8e3cfe83cfb';
const artifact = JSON.parse(readFileSync('./artifacts/contracts/NeuroTyonConsent.sol/NeuroTyonConsent.json', 'utf8'));
const ABI = artifact.abi;

// Target: register N datasets, measure gas and time at milestones
const TOTAL = 1000;
const MILESTONES = [100, 500, 1000];

const futureExpiry = BigInt(Math.floor(Date.now() / 1000) + 365 * 24 * 60 * 60);

async function main() {
  console.log('Deployer:', account.address);
  const startBalance = await publicClient.getBalance({ address: account.address });
  console.log('Starting balance:', Number(startBalance) / 1e18, 'POL');
  console.log('Contract:', CONSENT_ADDRESS);
  console.log('Target: register', TOTAL, 'datasets');
  console.log('');

  const allGas = [];
  const allTimes = [];
  let totalGas = 0n;
  const milestoneResults = {};
  const overallStart = Date.now();
  let currentNonce = await publicClient.getTransactionCount({ address: account.address });
  console.log('Starting nonce:', currentNonce);

  for (let i = 1; i <= TOTAL; i++) {
    const datasetId = 'bench_' + Date.now() + '_' + i;
    const terms = [
      i % 2 === 0,          // allowCommercialUse (alternate)
      i % 3 === 0,          // allowGeneticLinkage
      i % 4 === 0,          // allowMLTraining
      i % 5 === 0,          // allowCrossBorderTransfer
      futureExpiry,
      [],                   // allowedInstitutions (empty = all)
      [],                   // allowedCountries (empty = all)
      '',                   // dataUsePurpose (empty = any)
    ];

    const startTime = Date.now();
    try {
      const gasPrice = await publicClient.getGasPrice();

      const hash = await walletClient.writeContract({
        address: CONSENT_ADDRESS,
        abi: ABI,
        functionName: 'registerDataset',
        args: [datasetId, 'did:op:bench_' + i, 'ds_bench_' + i, terms],
        account,
        gasPrice,
        nonce: currentNonce,
      });

      const receipt = await publicClient.waitForTransactionReceipt({ hash, timeout: 120000 });
      const elapsed = Date.now() - startTime;
      const gasUsed = receipt.gasUsed;

      allGas.push(Number(gasUsed));
      allTimes.push(elapsed);
      totalGas += gasUsed;
      currentNonce++;

      // Progress log every 10
      if (i % 10 === 0 || MILESTONES.includes(i)) {
        const avgGas = allGas.reduce((a, b) => a + b, 0) / allGas.length;
        const avgTime = allTimes.reduce((a, b) => a + b, 0) / allTimes.length;
        console.log(`[${i}/${TOTAL}] gas=${gasUsed.toString()} avg_gas=${avgGas.toFixed(0)} avg_time=${avgTime.toFixed(0)}ms total_elapsed=${((Date.now() - overallStart) / 1000).toFixed(0)}s`);
      }

      // Record milestones
      if (MILESTONES.includes(i)) {
        const currentBalance = await publicClient.getBalance({ address: account.address });
        const costPOL = Number(startBalance - currentBalance) / 1e18;
        const avgGas = allGas.reduce((a, b) => a + b, 0) / allGas.length;
        const avgTime = allTimes.reduce((a, b) => a + b, 0) / allTimes.length;
        const minGas = Math.min(...allGas);
        const maxGas = Math.max(...allGas);

        milestoneResults[i] = {
          n: i,
          totalGasUsed: totalGas.toString(),
          avgGasPerRegistration: avgGas.toFixed(0),
          minGas,
          maxGas,
          avgTimeMs: avgTime.toFixed(0),
          totalElapsedSec: ((Date.now() - overallStart) / 1000).toFixed(1),
          costPOL: costPOL.toFixed(6),
          balanceRemaining: Number(currentBalance) / 1e18,
        };

        console.log('');
        console.log(`=== MILESTONE N=${i} ===`);
        console.log(`  Avg gas/registration: ${avgGas.toFixed(0)}`);
        console.log(`  Min/Max gas: ${minGas} / ${maxGas}`);
        console.log(`  Avg time: ${avgTime.toFixed(0)}ms`);
        console.log(`  Total cost so far: ${costPOL.toFixed(6)} POL`);
        console.log(`  Balance remaining: ${Number(currentBalance) / 1e18} POL`);
        console.log('');

        // Save intermediate results
        writeFileSync('scalability_results.json', JSON.stringify({
          milestones: milestoneResults,
          config: { contract: CONSENT_ADDRESS, deployer: account.address, network: 'Polygon PoS Mainnet' },
        }, null, 2));
      }

    } catch (e) {
      console.log(`[${i}/${TOTAL}] ERROR: ${e.message?.substring(0, 100)}`);
      // Wait and retry with fresh nonce
      await new Promise(r => setTimeout(r, 3000));
      currentNonce = await publicClient.getTransactionCount({ address: account.address });
      i--; // retry same index
      continue;
    }
  }

  // Final summary
  const finalBalance = await publicClient.getBalance({ address: account.address });
  const totalCost = Number(startBalance - finalBalance) / 1e18;
  const avgGas = allGas.reduce((a, b) => a + b, 0) / allGas.length;
  const avgTime = allTimes.reduce((a, b) => a + b, 0) / allTimes.length;

  console.log('');
  console.log('========================================');
  console.log('SCALABILITY BENCHMARK COMPLETE');
  console.log('========================================');
  console.log(`Total registrations: ${TOTAL}`);
  console.log(`Avg gas per registration: ${avgGas.toFixed(0)}`);
  console.log(`Avg time per registration: ${avgTime.toFixed(0)}ms`);
  console.log(`Total cost: ${totalCost.toFixed(6)} POL`);
  console.log(`Total elapsed: ${((Date.now() - overallStart) / 1000 / 60).toFixed(1)} minutes`);
  console.log(`Final balance: ${Number(finalBalance) / 1e18} POL`);

  // Paper-ready summary table
  console.log('');
  console.log('PAPER-READY TABLE:');
  console.log('N     | Avg Gas  | Avg Time | Total Cost (POL)');
  console.log('------|----------|----------|------------------');
  for (const m of MILESTONES) {
    if (milestoneResults[m]) {
      const r = milestoneResults[m];
      console.log(`${String(m).padStart(5)} | ${r.avgGasPerRegistration.padStart(8)} | ${(r.avgTimeMs + 'ms').padStart(8)} | ${r.costPOL}`);
    }
  }

  writeFileSync('scalability_results.json', JSON.stringify({
    milestones: milestoneResults,
    summary: { totalRegistrations: TOTAL, avgGas: avgGas.toFixed(0), avgTimeMs: avgTime.toFixed(0), totalCostPOL: totalCost.toFixed(6), totalElapsedMin: ((Date.now() - overallStart) / 1000 / 60).toFixed(1) },
    config: { contract: CONSENT_ADDRESS, deployer: account.address, network: 'Polygon PoS Mainnet' },
  }, null, 2));
  console.log('\nSaved to scalability_results.json');
}

main().catch(console.error);

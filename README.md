# NeuroTAIA Consent Prototype

Reference implementation for the NeuroTAIA dynamic-consent framework for neuroimaging data governance.

This repository accompanies the NeuroTAIA manuscript and provides a proof-of-concept implementation of participant-specific, revocable consent enforcement using Solidity smart contracts.

## Scope

The prototype supports predefined consent conditions related to:

- commercial use
- genetic linkage
- AI/ML training
- cross-border transfer
- consent expiration
- institutional restrictions
- country restrictions
- purpose restrictions

The system provides technical enforcement of recorded consent conditions. It does not by itself determine whether consent is legally valid, informed, freely given, or ethically sufficient.

## Repository Structure

- `contracts/`: Solidity smart contracts
- `scripts/`: deployment and evaluation scripts
- `results/`: scenario and scalability evaluation outputs
- `deployment.json`: Polygon deployment metadata
- `hardhat.config.ts`: Hardhat configuration
- `package.json`: JavaScript dependencies and commands

## Smart Contracts

- `contracts/NeuroTaiaConsent.sol`: main dynamic-consent smart contract
- `contracts/MockNTSToken.sol`: prototype token contract used for testing and deployment

## Deployed Contracts

The proof-of-concept contracts were deployed on Polygon PoS Mainnet.

- MockNTSToken: `0x2d1ba8cfa641e1f33af57f34f9c53c796347f4f9`
- NeuroTaiaConsent: `0x6ff8883269590cb7b381ef7663bbd5a60825b8a2`

Deployment metadata are provided in `deployment.json`.

## Installation

Run:

    npm install

## Environment Variables

Copy `.env.example` to `.env`, add your own credentials, and never commit the real `.env` file.

Required variables:

    PRIVATE_KEY=0xYOUR_PRIVATE_KEY_HERE
    POLYGON_RPC_URL=https://polygon-mainnet.g.alchemy.com/v2/YOUR_API_KEY_HERE

## Evaluation Outputs

- `results/scenarios_results.json`: outputs from predefined consent-enforcement scenarios
- `results/scalability_results.json`: outputs from scalability evaluation

## License

MIT License. See `LICENSE`.

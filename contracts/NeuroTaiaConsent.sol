NeuroTaia// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import "@openzeppelin/contracts/security/ReentrancyGuard.sol";

/**
 * @title NeuroTaiaConsent
 * @notice Dynamic consent management for neuroimaging data on Ocean Protocol
 * @dev Implements Kaye et al. (2015) dynamic consent model on-chain
 *
 * Architecture Position: Layer 4 (Governance & Incentive Layer)
 * Compatible with: Ocean Protocol DDO, Polygon (Ethereum L2), Paris EVM
 *
 * Key features vs existing systems:
 *   - HCP:       Static DUA (cannot be updated after signing)
 *   - OpenNeuro: CC0 waiver (irrevocable, no granularity)
 *   - MedRec:    No neuroimaging-specific design, centralised storage
 *   - NeuroTaia: Dynamic, 8-dimensional, revocable in <1 block (~2s on Polygon L2)
 *
 * Eight consent dimensions (ConsentTerms struct):
 *   D1: allowCommercialUse       -- Commercial research permission
 *   D2: allowGeneticLinkage      -- Genetic data linkage permission
 *   D3: allowMLTraining          -- AI/ML training data permission
 *   D4: allowCrossBorderTransfer -- Cross-border data transfer (GDPR Art. 49)
 *   D5: consentExpiresAt         -- Temporal consent boundary (Unix timestamp)
 *   D6: allowedInstitutions      -- Institutional whitelist
 *   D7: allowedCountries         -- Geographic jurisdiction whitelist
 *   D8: dataUsePurpose           -- Purpose specification constraint
 *
 * Security:
 *   - ReentrancyGuard on distributeReward() (Gami et al. 2023 threat class)
 *   - ownerOnly modifier on all consent modifications
 *   - All access attempts logged as immutable on-chain events (GDPR Art. 30)
 *
 * Paper reference:
 *   Kaye et al. (2015) Eur J Hum Genet -- Dynamic consent concept
 *   Buterin (2014) Ethereum whitepaper -- Smart contract basis
 *   Jwa & Poldrack (2022) Hum Brain Mapp -- Neuroimaging governance gap
 *   Gami et al. (2023) Trans Emerg Telecom Tech -- Smart contract vulnerabilities
 *   Lian et al. (2025) Softw Pract Exp -- Reentrancy detection
 *
 * NOTE: k-anonymity enforcement is performed off-chain in the ingestion
 * pipeline (ingestion_pipeline.py) BEFORE registerDataset() is called.
 * The pipeline computes quasi-identifier group sizes for the NTS Tier-1
 * field combination (StudyYear x AgeBin x SubjectSex) and rejects
 * registration if minimum k < 3 for datasets with N < 100.
 * See Appendix C for the complete ingestion pipeline specification.
 */

// ============================================================
// SECTION 1: Data Structures
// ============================================================

contract NeuroTaiaConsent is ReentrancyGuard {

    // --- Eight-dimensional consent schema ---
    // Each dimension is independently updatable via updateConsent()
    // All dimensions are atomically verified in checkAccess()
    // This is the core differentiator from HCP/OpenNeuro/MedRec
    struct ConsentTerms {
        bool allowCommercialUse;       // D1: Allow commercial research use
        bool allowGeneticLinkage;      // D2: Allow genetic data linkage (HCP restricted tier)
        bool allowMLTraining;          // D3: Allow use as AI/ML training data
        bool allowCrossBorderTransfer; // D4: Allow cross-border data transfer (GDPR Art. 49)
        uint256 consentExpiresAt;      // D5: Consent expiration timestamp (Unix, 0 = indefinite)
        string[] allowedInstitutions;  // D6: Permitted institution list (empty = allow all)
        string[] allowedCountries;     // D7: Permitted country codes (e.g., ["JP", "EE", "DE"])
        string dataUsePurpose;         // D8: Permitted purpose (e.g., "neurodegenerative_disease_only")
    }

    // --- Per-dataset record ---
    struct DatasetRecord {
        address owner;              // Participant wallet address
        string oceanDDO;            // Ocean Protocol DDO identifier
        string bidsDatasetId;       // BIDS dataset ID (e.g., "ds000001")
        ConsentTerms terms;         // Current consent terms
        bool isActive;              // Dataset activation status
        uint256 registeredAt;       // Registration timestamp
        uint256 lastUpdatedAt;      // Last consent modification timestamp
        uint256 accessCount;        // Total access count (transparency)
        uint256 rewardBalance;      // Unpaid NTS token balance (in wei)
    }

    // --- Access request log ---
    // All access attempts stored as immutable records (GDPR Art. 30: records of processing)
    struct AccessLog {
        address requester;
        string datasetId;
        uint256 timestamp;
        bool granted;
        string denyReason;  // Denial reason (transparency)
    }

    // ============================================================
    // SECTION 2: State Variables
    // ============================================================

    address public immutable admin;           // [Slither OPT-1] immutable: set once in constructor

    // datasetId => DatasetRecord
    mapping(string => DatasetRecord) public datasets;

    // datasetId => access logs
    mapping(string => AccessLog[]) public accessLogs;

    // List of all registered dataset IDs
    string[] public allDatasetIds;

    // NTS token address (Layer 4 reward system)
    address public immutable ntsTokenAddress; // [Slither OPT-2] immutable: set once in constructor

    // Verified institution registry (only IRB-approved institutions)
    mapping(address => bool) public verifiedInstitutions;
    mapping(address => string) public institutionNames;

    // ============================================================
    // SECTION 3: Events
    // All consent changes are recorded as immutable blockchain events
    // ============================================================

    event DatasetRegistered(
        string indexed datasetId,
        address indexed owner,
        string oceanDDO,
        uint256 timestamp
    );

    event ConsentUpdated(
        string indexed datasetId,
        address indexed owner,
        uint256 timestamp,
        string changeDescription
    );

    event ConsentRevoked(
        string indexed datasetId,
        address indexed owner,
        uint256 timestamp
    );

    event AccessGranted(
        string indexed datasetId,
        address indexed requester,
        uint256 timestamp
    );

    event AccessDenied(
        string indexed datasetId,
        address indexed requester,
        string reason,
        uint256 timestamp
    );

    event RewardDistributed(
        string indexed datasetId,
        address indexed owner,
        uint256 amount,
        uint256 timestamp
    );

    // ============================================================
    // SECTION 4: Modifiers
    // ============================================================

    modifier onlyAdmin() {
        require(msg.sender == admin, "Only admin");
        _;
    }

    modifier onlyDatasetOwner(string memory datasetId) {
        require(
            datasets[datasetId].owner == msg.sender,
            "Only dataset owner can modify consent"
        );
        _;
    }

    modifier datasetExists(string memory datasetId) {
        require(
            datasets[datasetId].owner != address(0),
            "Dataset not registered"
        );
        _;
    }

    constructor(address _ntsTokenAddress) {
        require(_ntsTokenAddress != address(0), "Invalid token address"); // [Slither L-1] zero-address validation
        admin = msg.sender;
        ntsTokenAddress = _ntsTokenAddress;
    }

    // ============================================================
    // SECTION 5: Core Functions
    // ============================================================

    /**
     * @notice Participant registers their neuroimaging dataset
     * @dev Links to Ocean Protocol DDO
     * @param datasetId    Unique dataset ID (e.g., "tohoku_bis_sub01")
     * @param oceanDDO     Ocean Protocol DDO address
     * @param bidsId       BIDS dataset identifier
     * @param terms        Initial consent terms
     */
    function registerDataset(
        string memory datasetId,
        string memory oceanDDO,
        string memory bidsId,
        ConsentTerms memory terms
    ) external {
        require(
            datasets[datasetId].owner == address(0),
            "Dataset ID already registered"
        );

        // If expiration is set, it must be in the future
        if (terms.consentExpiresAt > 0) {
            require(
                terms.consentExpiresAt > block.timestamp,
                "Expiry must be in the future"
            );
        }

        datasets[datasetId] = DatasetRecord({
            owner: msg.sender,
            oceanDDO: oceanDDO,
            bidsDatasetId: bidsId,
            terms: terms,
            isActive: true,
            registeredAt: block.timestamp,
            lastUpdatedAt: block.timestamp,
            accessCount: 0,
            rewardBalance: 0
        });

        allDatasetIds.push(datasetId);

        emit DatasetRegistered(datasetId, msg.sender, oceanDDO, block.timestamp);
    }

    /**
     * @notice Real-time consent modification -- key differentiator from HCP DUA
     * @dev <1 min propagation on Polygon L2 (~2 second block time)
     * @param datasetId        Dataset ID to modify
     * @param newTerms         New consent terms
     * @param changeDescription Reason for change (transparency record)
     *
     * Example use cases:
     *   - Revoke commercial use permission
     *   - Remove a country from allowed list
     *   - Extend consent period by one year
     */
    function updateConsent(
        string memory datasetId,
        ConsentTerms memory newTerms,
        string memory changeDescription
    ) external datasetExists(datasetId) onlyDatasetOwner(datasetId) {
        datasets[datasetId].terms = newTerms;
        datasets[datasetId].lastUpdatedAt = block.timestamp;

        emit ConsentUpdated(datasetId, msg.sender, block.timestamp, changeDescription);
    }

    /**
     * @notice Full consent withdrawal -- GDPR Article 7(3): withdraw at any time
     * @dev Data remains in storage but becomes inaccessible
     */
    function revokeConsent(
        string memory datasetId
    ) external datasetExists(datasetId) onlyDatasetOwner(datasetId) {
        datasets[datasetId].isActive = false;
        datasets[datasetId].lastUpdatedAt = block.timestamp;

        emit ConsentRevoked(datasetId, msg.sender, block.timestamp);
    }

    /**
     * @notice Atomic verification of all 8 consent dimensions before data access
     * @dev Called by Ocean Protocol Provider to determine access permission.
     *      All 8 dimensions must pass -- any single failure results in immediate denial.
     *
     * Verification order (all 8 dimensions):
     *   Step 1: isActive check (consent not revoked)
     *   Step 2: D5 -- consentExpiresAt (temporal boundary)
     *   Step 3: D1 -- allowCommercialUse
     *   Step 4: D2 -- allowGeneticLinkage
     *   Step 5: D3 -- allowMLTraining
     *   Step 6: D4 -- allowCrossBorderTransfer + D7 allowedCountries
     *   Step 7: D6 -- allowedInstitutions
     *   Step 8: D8 -- dataUsePurpose
     *
     * @param datasetId     Target dataset
     * @param requester     Requester wallet address
     * @param institution   Requester institution name
     * @param country       Requester country code (e.g., "JP")
     * @param purpose       Intended use purpose
     * @param isCommercial  Whether this is commercial use (D1 check)
     * @param isGeneticLinkage Whether genetic data linkage is involved (D2 check)
     * @param isMLTraining  Whether data will be used for ML training (D3 check)
     * @return granted      Access permission result
     * @return reason       Denial reason if applicable
     */
    function checkAccess(
        string memory datasetId,
        address requester,
        string memory institution,
        string memory country,
        string memory purpose,
        bool isCommercial,
        bool isGeneticLinkage,
        bool isMLTraining
    ) external datasetExists(datasetId) returns (bool granted, string memory reason) {
        DatasetRecord storage record = datasets[datasetId];

        // Step 1: Check activation status (consent revocation)
        if (!record.isActive) {
            _logAccess(datasetId, requester, false, "Consent revoked by owner");
            return (false, "Consent revoked by owner");
        }

        // Step 2: D5 -- Check expiration (temporal boundary)
        if (record.terms.consentExpiresAt > 0 &&
            block.timestamp > record.terms.consentExpiresAt) {
            _logAccess(datasetId, requester, false, "Consent expired");
            return (false, "Consent expired");
        }

        // Step 3: D1 -- Check commercial use permission
        if (isCommercial && !record.terms.allowCommercialUse) {
            _logAccess(datasetId, requester, false, "Commercial use not permitted");
            return (false, "Commercial use not permitted");
        }

        // Step 4: D2 -- Check genetic data linkage permission
        if (isGeneticLinkage && !record.terms.allowGeneticLinkage) {
            _logAccess(datasetId, requester, false, "Genetic linkage not permitted");
            return (false, "Genetic linkage not permitted");
        }

        // Step 5: D3 -- Check ML training data permission
        if (isMLTraining && !record.terms.allowMLTraining) {
            _logAccess(datasetId, requester, false, "ML training use not permitted");
            return (false, "ML training use not permitted");
        }

        // Step 6: D4 + D7 -- Check cross-border + country whitelist (GDPR Art. 49)
        if (!record.terms.allowCrossBorderTransfer) {
            if (!_isAllowedCountry(record.terms.allowedCountries, country)) {
                _logAccess(datasetId, requester, false, "Cross-border transfer not permitted");
                return (false, "Cross-border transfer not permitted for this country");
            }
        }

        // Step 7: D6 -- Check institution whitelist
        if (record.terms.allowedInstitutions.length > 0) {
            if (!_isAllowedInstitution(record.terms.allowedInstitutions, institution)) {
                _logAccess(datasetId, requester, false, "Institution not in allowed list");
                return (false, "Institution not in allowed list");
            }
        }

        // Step 8: D8 -- Check purpose specification
        if (bytes(record.terms.dataUsePurpose).length > 0) {
            if (keccak256(bytes(purpose)) != keccak256(bytes(record.terms.dataUsePurpose))) {
                _logAccess(datasetId, requester, false, "Purpose does not match consent terms");
                return (false, "Purpose does not match consent terms");
            }
        }

        // All 8 consent dimensions passed -- grant access
        record.accessCount++;
        _logAccess(datasetId, requester, true, "");

        emit AccessGranted(datasetId, requester, block.timestamp);
        return (true, "Access granted -- all 8 consent dimensions verified");
    }

    /**
     * @notice Distribute NTS token reward to participant upon data access
     * @dev Called by Ocean Protocol after Datatoken purchase confirmation.
     *      ReentrancyGuard applied (Gami et al. 2023: reentrancy is critical
     *      vulnerability class in smart contract health systems)
     */
    function distributeReward(
        string memory datasetId,
        uint256 rewardAmount
    ) external onlyAdmin nonReentrant datasetExists(datasetId) {
        datasets[datasetId].rewardBalance += rewardAmount;

        emit RewardDistributed(
            datasetId,
            datasets[datasetId].owner,
            rewardAmount,
            block.timestamp
        );
    }

    // ============================================================
    // SECTION 6: View Functions (gas-free reads)
    // ============================================================

    function getConsentTerms(
        string memory datasetId
    ) external view datasetExists(datasetId) returns (ConsentTerms memory) {
        return datasets[datasetId].terms;
    }

    function isConsentValid(
        string memory datasetId
    ) external view datasetExists(datasetId) returns (bool) {
        DatasetRecord storage record = datasets[datasetId];
        if (!record.isActive) return false;
        if (record.terms.consentExpiresAt > 0 &&
            block.timestamp > record.terms.consentExpiresAt) return false;
        return true;
    }

    function getAccessHistory(
        string memory datasetId
    ) external view returns (AccessLog[] memory) {
        return accessLogs[datasetId];
    }

    function getTotalDatasets() external view returns (uint256) {
        return allDatasetIds.length;
    }

    // ============================================================
    // SECTION 7: Internal Helpers
    // ============================================================

    function _logAccess(
        string memory datasetId,
        address requester,
        bool granted,
        string memory reason
    ) internal {
        accessLogs[datasetId].push(AccessLog({
            requester: requester,
            datasetId: datasetId,
            timestamp: block.timestamp,
            granted: granted,
            denyReason: reason
        }));

        if (!granted) {
            emit AccessDenied(datasetId, requester, reason, block.timestamp);
        }
    }

    function _isAllowedCountry(
        string[] memory allowed,
        string memory country
    ) internal pure returns (bool) {
        if (allowed.length == 0) return true; // Empty list = allow all
        for (uint i = 0; i < allowed.length; i++) {
            if (keccak256(bytes(allowed[i])) == keccak256(bytes(country))) {
                return true;
            }
        }
        return false;
    }

    function _isAllowedInstitution(
        string[] memory allowed,
        string memory institution
    ) internal pure returns (bool) {
        for (uint i = 0; i < allowed.length; i++) {
            if (keccak256(bytes(allowed[i])) == keccak256(bytes(institution))) {
                return true;
            }
        }
        return false;
    }
}

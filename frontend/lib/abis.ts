// Minimal ABIs for the contract views and user actions the UI needs.
// Contract state is authoritative; nothing here fabricates values.

export const erc20Abi = [
  {
    type: "function",
    name: "balanceOf",
    stateMutability: "view",
    inputs: [{ name: "account", type: "address" }],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "allowance",
    stateMutability: "view",
    inputs: [
      { name: "owner", type: "address" },
      { name: "spender", type: "address" },
    ],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "approve",
    stateMutability: "nonpayable",
    inputs: [
      { name: "spender", type: "address" },
      { name: "amount", type: "uint256" },
    ],
    outputs: [{ type: "bool" }],
  },
] as const;

export const vaultAbi = [
  {
    type: "function",
    name: "state",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "uint8" }],
  },
  {
    type: "function",
    name: "currentEpochId",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "uint64" }],
  },
  {
    type: "function",
    name: "pendingEnrollment",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "pendingDeposit",
    stateMutability: "view",
    inputs: [{ name: "account", type: "address" }],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "getEpoch",
    stateMutability: "view",
    inputs: [{ name: "epochId", type: "uint64" }],
    outputs: [
      {
        type: "tuple",
        components: [
          { name: "id", type: "uint64" },
          { name: "totalPrincipal", type: "uint256" },
          { name: "totalShares", type: "uint256" },
          { name: "lpAllocation", type: "uint256" },
          { name: "marginAllocation", type: "uint256" },
          { name: "distributable", type: "uint256" },
          { name: "redeemed", type: "uint256" },
          { name: "startedAt", type: "uint64" },
          { name: "duration", type: "uint64" },
          { name: "entryPriceWad", type: "uint256" },
          { name: "termsHash", type: "bytes32" },
          { name: "finalized", type: "bool" },
        ],
      },
    ],
  },
  {
    type: "function",
    name: "entitlement",
    stateMutability: "view",
    inputs: [
      { name: "epochId", type: "uint64" },
      { name: "account", type: "address" },
    ],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "enroll",
    stateMutability: "nonpayable",
    inputs: [{ name: "amount", type: "uint256" }],
    outputs: [],
  },
  {
    type: "function",
    name: "cancelEnrollment",
    stateMutability: "nonpayable",
    inputs: [],
    outputs: [],
  },
  {
    type: "function",
    name: "redeem",
    stateMutability: "nonpayable",
    inputs: [{ name: "epochId", type: "uint64" }],
    outputs: [],
  },
  {
    type: "event",
    name: "Enrolled",
    inputs: [
      { name: "account", type: "address", indexed: true },
      { name: "epochId", type: "uint64", indexed: false },
      { name: "amount", type: "uint256", indexed: false },
    ],
    anonymous: false,
  },
  {
    type: "event",
    name: "Redeemed",
    inputs: [
      { name: "epochId", type: "uint64", indexed: true },
      { name: "account", type: "address", indexed: true },
      { name: "amount", type: "uint256", indexed: false },
    ],
    anonymous: false,
  },
] as const;

export const underwriterAbi = [
  {
    type: "function",
    name: "frozen",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "bool" }],
  },
  {
    type: "function",
    name: "insolvent",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "bool" }],
  },
  {
    type: "function",
    name: "totalReserved",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "totalPremiumEarned",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "totalPremiumPending",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "getPolicy",
    stateMutability: "view",
    inputs: [{ name: "epochId", type: "uint64" }],
    outputs: [
      {
        type: "tuple",
        components: [
          { name: "id", type: "uint64" },
          { name: "maxPayout", type: "uint256" },
          { name: "reserved", type: "uint256" },
          { name: "premiumPending", type: "uint256" },
          { name: "premiumEarned", type: "uint256" },
          { name: "claimsPaid", type: "uint256" },
          { name: "entryCapital", type: "uint256" },
          { name: "coverageBps", type: "uint16" },
          { name: "maxPayoutBps", type: "uint16" },
          { name: "termsHash", type: "bytes32" },
          { name: "active", type: "bool" },
          { name: "finalized", type: "bool" },
          { name: "cancelled", type: "bool" },
        ],
      },
    ],
  },
  {
    type: "function",
    name: "maxDeposit",
    stateMutability: "view",
    inputs: [{ name: "account", type: "address" }],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "maxRedeem",
    stateMutability: "view",
    inputs: [{ name: "account", type: "address" }],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "deposit",
    stateMutability: "nonpayable",
    inputs: [
      { name: "assets", type: "uint256" },
      { name: "receiver", type: "address" },
    ],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "redeem",
    stateMutability: "nonpayable",
    inputs: [
      { name: "shares", type: "uint256" },
      { name: "receiver", type: "address" },
      { name: "owner", type: "address" },
    ],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "event",
    name: "ClaimPaid",
    inputs: [
      { name: "epochId", type: "uint64", indexed: true },
      { name: "to", type: "address", indexed: true },
      { name: "amount", type: "uint256", indexed: false },
    ],
    anonymous: false,
  },
] as const;

export const adapterAbi = [
  {
    type: "function",
    name: "confirmedExposureWad",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "int256" }],
  },
  {
    type: "function",
    name: "requestedExposureWad",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "int256" }],
  },
  {
    type: "function",
    name: "pendingRequestId",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "uint64" }],
  },
  {
    type: "function",
    name: "aggregateVenueExposureWad",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "int256" }],
  },
  {
    type: "function",
    name: "paused",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "bool" }],
  },
  {
    type: "event",
    name: "ExposureRequested",
    inputs: [
      { name: "requestId", type: "uint64", indexed: true },
      { name: "epochId", type: "uint64", indexed: false },
      { name: "targetExposureWad", type: "int256", indexed: false },
      { name: "collateralDelta", type: "uint256", indexed: false },
      { name: "minPriceWad", type: "uint256", indexed: false },
      { name: "maxPriceWad", type: "uint256", indexed: false },
      { name: "expiry", type: "uint64", indexed: false },
    ],
    anonymous: false,
  },
  {
    type: "event",
    name: "ExposureConfirmed",
    inputs: [
      { name: "requestId", type: "uint64", indexed: true },
      { name: "confirmedExposureWad", type: "int256", indexed: false },
    ],
    anonymous: false,
  },
] as const;

export const hedgeTargetEventSignature =
  "HedgeTargetSet(uint64,uint64,int256,uint256,uint256,uint160,uint64)";

// Events added for the critical-drift path and per-stage evidence.
export const hookSignalAbi = [
  {
    type: "event",
    name: "HedgeTargetSet",
    inputs: [
      { name: "epochId", type: "uint64", indexed: true },
      { name: "requestId", type: "uint64", indexed: true },
      { name: "targetWad", type: "int256", indexed: false },
      { name: "ethExposureWad", type: "uint256", indexed: false },
      { name: "priceWad", type: "uint256", indexed: false },
      { name: "sqrtPriceX96", type: "uint160", indexed: false },
      { name: "timestamp", type: "uint64", indexed: false },
      { name: "criticalDrift", type: "bool", indexed: false },
      { name: "unhedgedWad", type: "uint256", indexed: false },
    ],
    anonymous: false,
  },
] as const;

export const callbackAbi = [
  {
    type: "event",
    name: "HedgeDispatched",
    inputs: [
      { name: "epochId", type: "uint64", indexed: true },
      { name: "signalId", type: "uint64", indexed: true },
      { name: "dispatchId", type: "uint64", indexed: false },
      { name: "requestId", type: "uint64", indexed: false },
      { name: "targetWad", type: "int256", indexed: false },
      { name: "observationTime", type: "uint256", indexed: false },
      { name: "dispatchTime", type: "uint64", indexed: false },
      { name: "expiry", type: "uint64", indexed: false },
      { name: "criticalDrift", type: "bool", indexed: false },
      { name: "unhedgedWad", type: "uint256", indexed: false },
    ],
    anonymous: false,
  },
  {
    type: "event",
    name: "HedgeSettled",
    inputs: [
      { name: "requestId", type: "uint64", indexed: true },
      { name: "signalId", type: "uint64", indexed: false },
      { name: "expired", type: "bool", indexed: false },
      { name: "settledTime", type: "uint64", indexed: false },
      { name: "confirmedWad", type: "int256", indexed: false },
      { name: "unhedgedAtConfirmation", type: "uint256", indexed: false },
    ],
    anonymous: false,
  },
  {
    type: "event",
    name: "Skipped",
    inputs: [{ name: "reason", type: "string", indexed: false }],
    anonymous: false,
  },
] as const;

export const reactiveAbi = [
  {
    type: "event",
    name: "HedgeRelayed",
    inputs: [
      { name: "epochId", type: "uint64", indexed: true },
      { name: "signalId", type: "uint64", indexed: true },
      { name: "dispatchId", type: "uint64", indexed: false },
      { name: "recipient", type: "address", indexed: false },
      { name: "observationTime", type: "uint64", indexed: false },
      { name: "requestTime", type: "uint64", indexed: false },
    ],
    anonymous: false,
  },
] as const;

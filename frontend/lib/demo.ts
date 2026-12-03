import { encodeFunctionData, getAddress } from "viem";
import type { Address } from "viem";

export const OPEN_MINT_ABI = [
  {
    type: "function",
    name: "mint",
    stateMutability: "nonpayable",
    inputs: [
      { name: "to", type: "address" },
      { name: "amount", type: "uint256" },
    ],
    outputs: [],
  },
] as const;

export const POOL_SWAP_TEST_ABI = [
  {
    type: "function",
    name: "swap",
    stateMutability: "payable",
    inputs: [
      {
        name: "key",
        type: "tuple",
        components: [
          { name: "currency0", type: "address" },
          { name: "currency1", type: "address" },
          { name: "fee", type: "uint24" },
          { name: "tickSpacing", type: "int24" },
          { name: "hooks", type: "address" },
        ],
      },
      {
        name: "params",
        type: "tuple",
        components: [
          { name: "zeroForOne", type: "bool" },
          { name: "amountSpecified", type: "int256" },
          { name: "sqrtPriceLimitX96", type: "uint160" },
        ],
      },
      {
        name: "testSettings",
        type: "tuple",
        components: [
          { name: "takeClaims", type: "bool" },
          { name: "settleUsingBurn", type: "bool" },
        ],
      },
      { name: "hookData", type: "bytes" },
    ],
    outputs: [{ type: "int256" }],
  },
] as const;

export const MAX_SQRT_PRICE = 1_461_446_703_485_210_103_287_273_052_039_753_663n;

export type DemoPoolKey = {
  currency0: Address;
  currency1: Address;
  fee: number;
  tickSpacing: number;
  hooks: Address;
};

/// @notice Approve the swap helper to spend a test token.
export const approveSpend = (token: Address, spender: Address, amount: bigint) =>
  encodeFunctionData({
    abi: [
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
    ] as const,
    functionName: "approve",
    args: [getAddress(spender), amount],
  });

export const mintTestToken = (token: Address, to: Address, amount: bigint) =>
  encodeFunctionData({ abi: OPEN_MINT_ABI, functionName: "mint", args: [to, amount] });

/// @notice Swap USDC into the managed pool to move LP exposure past the drift band.
/// This is a user-driven demo action; the hedge itself is executed by Reactive Omni.
export const triggerHedgeSignal = (swapHelper: Address, key: DemoPoolKey, usdcInput: bigint) =>
  encodeFunctionData({
    abi: POOL_SWAP_TEST_ABI,
    functionName: "swap",
    args: [
      key,
      // USDC is currency1 in this pool: sell it for ETH (zeroForOne = false).
      { zeroForOne: false, amountSpecified: -usdcInput, sqrtPriceLimitX96: MAX_SQRT_PRICE },
      { takeClaims: false, settleUsingBurn: false },
      "0x",
    ],
  });

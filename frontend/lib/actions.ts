import { encodeFunctionData } from "viem";
import type { Address } from "viem";
import { erc20Abi, underwriterAbi, vaultAbi } from "./abis";

export const calldata = {
  approve: (spender: Address, amount: bigint) =>
    encodeFunctionData({ abi: erc20Abi, functionName: "approve", args: [spender, amount] }),
  enroll: (amount: bigint) => encodeFunctionData({ abi: vaultAbi, functionName: "enroll", args: [amount] }),
  cancelEnrollment: () => encodeFunctionData({ abi: vaultAbi, functionName: "cancelEnrollment" }),
  redeemLp: (epochId: bigint) => encodeFunctionData({ abi: vaultAbi, functionName: "redeem", args: [epochId] }),
  underwriterDeposit: (amount: bigint, receiver: Address) =>
    encodeFunctionData({ abi: underwriterAbi, functionName: "deposit", args: [amount, receiver] }),
  underwriterRedeem: (shares: bigint, receiver: Address, owner: Address) =>
    encodeFunctionData({ abi: underwriterAbi, functionName: "redeem", args: [shares, receiver, owner] }),
};

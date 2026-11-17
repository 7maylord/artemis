"use client";

import type { Address } from "viem";
import { readContract } from "viem/actions";
import { adapterAbi, erc20Abi, underwriterAbi, vaultAbi } from "./abis";
import { getPublicClient } from "./client";
import { addresses, formatUnits, wadToNumber } from "./config";
import { usePolling } from "./hooks";

const STATE_NAMES = ["Enrolling", "Activating", "Active", "Closing", "Settled", "Cancelling", "Refunded"] as const;

export type Snapshot = {
  epochId: number;
  stateLabel: string;
  totalPrincipal: bigint;
  distributable: bigint;
  redeemed: bigint;
  entitlement: bigint;
  pendingEnrollment: bigint;
  lpAllocation: bigint;
  marginAllocation: bigint;
  entryPriceWad: bigint;
  underwriterFrozen: boolean;
  insolvent: boolean;
  totalReserved: bigint;
  premiumEarned: bigint;
  premiumPending: bigint;
  claimsPaid: bigint;
  policyReserved: bigint;
  policyMaxPayout: bigint;
  maxDeposit: bigint;
  maxRedeem: bigint;
  confirmedExposure: bigint;
  requestedExposure: bigint;
  pendingRequestId: number;
  adapterPaused: boolean;
  usdcBalance: bigint;
  usdcAllowance: bigint;
  underwriterShares: bigint;
};

async function read<T>(address: Address | null, abi: unknown, functionName: string, args: unknown[] = []): Promise<T | null> {
  if (!address) return null;
  try {
    return (await readContract(getPublicClient(), {
      address,
      abi: abi as never,
      functionName,
      args: args as never,
    })) as T;
  } catch {
    return null;
  }
}

export function useSnapshot(account: Address | null, enabled = true) {
  return usePolling<Snapshot>(async () => {
    const client = getPublicClient();
    const { lpVault, underwriter, adapter, usdc } = addresses;
    if (!lpVault || !underwriter || !adapter || !usdc) {
      throw new Error("Contract addresses are not configured. Set NEXT_PUBLIC_*_ADDRESS values.");
    }

    const epochId = await read<bigint>(lpVault, vaultAbi, "currentEpochId");
    const epoch = await read<{
      totalPrincipal: bigint;
      distributable: bigint;
      redeemed: bigint;
      lpAllocation: bigint;
      marginAllocation: bigint;
      entryPriceWad: bigint;
    }>(lpVault, vaultAbi, "getEpoch", [epochId ?? 0n]);
    const stateCode = await read<number>(lpVault, vaultAbi, "state");
    const policy = await read<{
      claimsPaid: bigint;
      reserved: bigint;
      maxPayout: bigint;
    }>(underwriter, underwriterAbi, "getPolicy", [epochId ?? 0n]);

    const [confirmed, requested, pendingId, paused] = await Promise.all([
      read<bigint>(adapter, adapterAbi, "confirmedExposureWad"),
      read<bigint>(adapter, adapterAbi, "requestedExposureWad"),
      read<bigint>(adapter, adapterAbi, "pendingRequestId"),
      read<boolean>(adapter, adapterAbi, "paused"),
    ]);

    const balance = account ? await read<bigint>(usdc, erc20Abi, "balanceOf", [account]) : null;
    const allowance = account ? await read<bigint>(usdc, erc20Abi, "allowance", [account, lpVault]) : null;
    const shares = account ? await read<bigint>(underwriter, erc20Abi, "balanceOf", [account]) : null;

    // Verify the client can reach a chain; otherwise surface a state error.
    await client.getBlockNumber();

    return {
      epochId: Number(epochId ?? 0n),
      stateLabel: STATE_NAMES[stateCode ?? 0] ?? "Unknown",
      totalPrincipal: epoch?.totalPrincipal ?? 0n,
      distributable: epoch?.distributable ?? 0n,
      redeemed: epoch?.redeemed ?? 0n,
      entitlement: account
        ? (await read<bigint>(lpVault, vaultAbi, "entitlement", [epochId ?? 0n, account])) ?? 0n
        : 0n,
      pendingEnrollment:
        (await read<bigint>(lpVault, vaultAbi, "pendingEnrollment")) ?? 0n,
      lpAllocation: epoch?.lpAllocation ?? 0n,
      marginAllocation: epoch?.marginAllocation ?? 0n,
      entryPriceWad: epoch?.entryPriceWad ?? 0n,
      underwriterFrozen: (await read<boolean>(underwriter, underwriterAbi, "frozen")) ?? false,
      insolvent: (await read<boolean>(underwriter, underwriterAbi, "insolvent")) ?? false,
      totalReserved: (await read<bigint>(underwriter, underwriterAbi, "totalReserved")) ?? 0n,
      premiumEarned: (await read<bigint>(underwriter, underwriterAbi, "totalPremiumEarned")) ?? 0n,
      premiumPending: (await read<bigint>(underwriter, underwriterAbi, "totalPremiumPending")) ?? 0n,
      claimsPaid: policy?.claimsPaid ?? 0n,
      policyReserved: policy?.reserved ?? 0n,
      policyMaxPayout: policy?.maxPayout ?? 0n,
      maxDeposit: account
        ? (await read<bigint>(underwriter, underwriterAbi, "maxDeposit", [account])) ?? 0n
        : 0n,
      maxRedeem: account
        ? (await read<bigint>(underwriter, underwriterAbi, "maxRedeem", [account])) ?? 0n
        : 0n,
      confirmedExposure: confirmed ?? 0n,
      requestedExposure: requested ?? 0n,
      pendingRequestId: Number(pendingId ?? 0n),
      adapterPaused: paused ?? false,
      usdcBalance: balance ?? 0n,
      usdcAllowance: allowance ?? 0n,
      underwriterShares: shares ?? 0n,
    };
  }, 6_000, enabled);
}

export function formatUsdc(value: bigint): string {
  return formatUnits(value, 6);
}

export function formatWad(value: bigint): string {
  return wadToNumber(value);
}

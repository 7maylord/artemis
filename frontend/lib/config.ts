// Browser-safe configuration. Only NEXT_PUBLIC_ variables are readable here.
// No privileged keys belong in this module or anywhere in the frontend.

import { getAddress } from "viem";

export const CHAIN_ID = 1301;
export const EXPLORER = "https://sepolia.uniscan.xyz";

const primaryRpc = process.env.NEXT_PUBLIC_RPC_URL?.trim();
export const RPC_URLS = [
  ...(primaryRpc ? [primaryRpc] : []),
  "https://sepolia.unichain.org",
] as const;

export const LASNA_RPC = "https://lasna-rpc.rnk.dev";

function address(value: string | undefined): `0x${string}` | null {
  if (!value || !/^0x[0-9a-fA-F]{40}$/.test(value.trim())) return null;
  try {
    // Normalize to EIP-55 checksum; viem rejects mixed-case addresses with an invalid checksum.
    return getAddress(value.trim());
  } catch {
    return null;
  }
}

export const addresses = {
  usdc: address(process.env.NEXT_PUBLIC_USDC_ADDRESS),
  lpVault: address(process.env.NEXT_PUBLIC_LP_VAULT_ADDRESS),
  underwriter: address(process.env.NEXT_PUBLIC_UNDERWRITER_ADDRESS),
  settlement: address(process.env.NEXT_PUBLIC_SETTLEMENT_ADDRESS),
  adapter: address(process.env.NEXT_PUBLIC_ADAPTER_ADDRESS),
  hook: address(process.env.NEXT_PUBLIC_HOOK_ADDRESS),
  reactive: address(process.env.NEXT_PUBLIC_ARTEMIS_REACTIVE),
  callback: address(process.env.NEXT_PUBLIC_ARTEMIS_CALLBACK),
  veth: address(process.env.NEXT_PUBLIC_VETH_ADDRESS),
  poolSwapTest: address(process.env.NEXT_PUBLIC_POOL_SWAP_TEST_ADDRESS),
};

export const deploymentBlock = (() => {
  const raw = process.env.NEXT_PUBLIC_DEPLOYMENT_BLOCK?.trim();
  const parsed = raw ? Number(raw) : NaN;
  return Number.isSafeInteger(parsed) && parsed > 0 ? parsed : 0;
})();

/** Demo fixtures are opt-in and visibly labelled in every panel that uses them. */
export const fixturesEnabled = process.env.NEXT_PUBLIC_DEMO_FIXTURES === "1";

export function isConfigured(): boolean {
  return Boolean(addresses.usdc && addresses.lpVault && addresses.underwriter);
}

export function txUrl(hash: string): string {
  return `${EXPLORER}/tx/${hash}`;
}

export function addressUrl(addr: string): string {
  return `${EXPLORER}/address/${addr}`;
}

export function shortAddress(addr: string | null | undefined): string {
  if (!addr) return "—";
  return `${addr.slice(0, 6)}…${addr.slice(-4)}`;
}

export function formatUnits(value: bigint, decimals: number): string {
  const negative = value < 0n;
  const abs = negative ? -value : value;
  const base = 10n ** BigInt(decimals);
  const whole = abs / base;
  const fraction = abs % base;
  const fracText = decimals === 0 ? "" : `.${fraction.toString().padStart(decimals, "0").replace(/0+$/, "")}`;
  return `${negative ? "-" : ""}${whole.toLocaleString("en-US")}${fracText}`;
}

export function wadToNumber(value: bigint): string {
  return formatUnits(value, 18);
}

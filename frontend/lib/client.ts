import { createPublicClient, defineChain, fallback, http, toEventSelector } from "viem";
import type { AbiEvent, Address, Log } from "viem";
import { CHAIN_ID, LASNA_RPC, RPC_URLS } from "./config";
import { hedgeTargetEventSignature } from "./abis";

export const chain = defineChain({
  id: CHAIN_ID,
  name: "Unichain Sepolia",
  nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
  rpcUrls: { default: { http: [...RPC_URLS] } },
  blockExplorers: {
    default: {
      name: "Uniscan",
      url: "https://sepolia.uniscan.xyz",
    },
  },
  testnet: true,
});

let cached: ReturnType<typeof createPublicClient> | null = null;

export function getPublicClient() {
  if (!cached) {
    cached = createPublicClient({
      chain,
      transport: fallback(RPC_URLS.map((url) => http(url, { timeout: 10_000 })), {
        rank: false,
        retryCount: 2,
      }),
    });
  }
  return cached;
}

export const hedgeTargetTopic = toEventSelector(hedgeTargetEventSignature);

let cachedLasna: ReturnType<typeof createPublicClient> | null = null;

export function getLasnaClient() {
  if (!cachedLasna) {
    cachedLasna = createPublicClient({
      chain: defineChain({
        id: 5318007,
        name: "Reactive Lasna",
        nativeCurrency: { name: "lREACT", symbol: "lREACT", decimals: 18 },
        rpcUrls: { default: { http: [LASNA_RPC] } },
      }),
      transport: http(LASNA_RPC, { timeout: 10_000 }),
    });
  }
  return cachedLasna;
}

export type LogPage = {
  logs: Log[];
  error: string | null;
  lastBlock: bigint;
};

/**
 * Deployment-block-bounded, chunked log reads. Bounds the work per poll so an
 * RPC that throttles cannot stall the whole UI, and returns partial results
 * with an explicit error instead of silently dropping history.
 */
export async function fetchLogsBounded(params: {
  address: Address;
  event: AbiEvent;
  fromBlock: bigint;
  toBlock: bigint;
  chunkSize?: number;
  maxChunks?: number;
}): Promise<LogPage> {
  const client = getPublicClient();
  const chunkSize = BigInt(params.chunkSize ?? 2_000);
  const maxChunks = params.maxChunks ?? 10;
  const logs: Log[] = [];
  let cursor = params.fromBlock;
  let chunks = 0;
  let error: string | null = null;

  while (cursor <= params.toBlock && chunks < maxChunks) {
    const end = cursor + chunkSize - 1n > params.toBlock ? params.toBlock : cursor + chunkSize - 1n;
    try {
      const page = await client.getLogs({
        address: params.address,
        event: params.event,
        fromBlock: cursor,
        toBlock: end,
      });
      logs.push(...page);
    } catch (e) {
      error = e instanceof Error ? e.message : "RPC log read failed";
      break;
    }
    cursor = end + 1n;
    chunks += 1;
  }

  return { logs, error, lastBlock: cursor - 1n };
}

import { createPublicClient, defineChain, fallback, http } from "viem";
import type { AbiEvent, Address, Log } from "viem";
import { CHAIN_ID, LASNA_RPC, RPC_URLS } from "./config";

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

export const hedgeTargetTopic =
  "0x660e974b77e3ba7ba49b9b31a1f3ba6afeaa572bcb0118b1d0cc6cde2d095f9e"; // legacy HedgeTargetSet topic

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


const delay = (ms: number) => new Promise((r) => setTimeout(r, ms));

function isRateLimit(e: unknown): boolean {
  const m = e instanceof Error ? e.message.toLowerCase() : String(e).toLowerCase();
  return m.includes("429") || m.includes("rate limit") || m.includes("too many requests") || m.includes("exceeded");
}

async function getLogsWithRetry(
  client: ReturnType<typeof getPublicClient>,
  params: { address: Address; event: AbiEvent; fromBlock: bigint; toBlock: bigint },
  attempts = 4,
): Promise<Log[]> {
  let lastErr: unknown;
  for (let i = 0; i < attempts; i += 1) {
    try {
      return await client.getLogs(params);
    } catch (e) {
      lastErr = e;
      if (isRateLimit(e) && i < attempts - 1) {
        await delay(400 * 2 ** i); // bounded exponential backoff on 429
        continue;
      }
      throw e;
    }
  }
  throw lastErr;
}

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
  const chunkSize = BigInt(Math.min(params.chunkSize ?? 1_000, 1_000));
  const maxChunks = params.maxChunks ?? 4;
  const logs: Log[] = [];
  let cursor = params.fromBlock;
  let chunks = 0;
  let error: string | null = null;

  while (cursor <= params.toBlock && chunks < maxChunks) {
    const end = cursor + chunkSize - 1n > params.toBlock ? params.toBlock : cursor + chunkSize - 1n;
    try {
      const page = await getLogsWithRetry(client, {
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
    // Gentle pacing to avoid `429` rate limits on shared/public RPCs.
    if (cursor <= params.toBlock && chunks < maxChunks) await delay(150);
  }

  return { logs, error, lastBlock: cursor - 1n };
}

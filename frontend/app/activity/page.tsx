"use client";

import { useCallback } from "react";
import { parseAbiItem } from "viem";
import type { Address } from "viem";
import { fetchLogsBounded } from "@/lib/client";
import { addressUrl, addresses, deploymentBlock, isConfigured, shortAddress, txUrl } from "@/lib/config";
import { usePolling } from "@/lib/hooks";
import { Banner, Panel, Stat } from "@/components/ui";

type Row = {
  label: string;
  address: Address;
  blockNumber: bigint;
  txHash: `0x${string}`;
  args: Record<string, unknown>;
};

const eventDefs = [
  { label: "Enrollment", signature: "event Enrolled(address indexed account, uint64 epochId, uint256 amount)", key: "lpVault" as const },
  { label: "Redemption", signature: "event Redeemed(uint64 indexed epochId, address indexed account, uint256 amount)", key: "lpVault" as const },
  { label: "Hedge requested", signature: "event ExposureRequested(uint64 indexed requestId, uint64 epochId, int256 targetExposureWad, uint256 collateralDelta, uint256 minPriceWad, uint256 maxPriceWad, uint64 expiry)", key: "adapter" as const },
  { label: "Hedge confirmed", signature: "event ExposureConfirmed(uint64 indexed requestId, int256 confirmedExposureWad)", key: "adapter" as const },
  { label: "Claim paid", signature: "event ClaimPaid(uint64 indexed epochId, address indexed to, uint256 amount)", key: "underwriter" as const },
];

function text(value: unknown): string {
  if (typeof value === "bigint") return value.toString();
  if (typeof value === "string") return value;
  return String(value ?? "—");
}

export default function ActivityPage() {
  const loader = useCallback(async () => {
    if (!isConfigured()) throw new Error("Contracts are not configured");
    const client = (await import("@/lib/client")).getPublicClient();
    const latest = await client.getBlockNumber();
    const from = deploymentBlock > 0 ? BigInt(deploymentBlock) : latest - 2_000n > 0n ? latest - 2_000n : 0n;

    const results = await Promise.all(
      eventDefs.map(async (def) => {
        const address = addresses[def.key];
        if (!address) return null;
        const page = await fetchLogsBounded({
          address,
          event: parseAbiItem(def.signature) as ReturnType<typeof parseAbiItem> as never,
          fromBlock: from,
          toBlock: latest,
          chunkSize: 2_000,
          maxChunks: 10,
        });
        const rows: Row[] = (page.logs as unknown as Array<{
          blockNumber: bigint | null;
          transactionHash: `0x${string}` | null;
          args?: Record<string, unknown>;
        }>).map((log) => ({
          label: def.label,
          address,
          blockNumber: log.blockNumber ?? 0n,
          txHash: log.transactionHash ?? "0x",
          args: log.args ?? {},
        }));
        return { rows, error: page.error };
      }),
    );

    const rows = results.flatMap((r) => r?.rows ?? []).sort((a, b) => Number(b.blockNumber - a.blockNumber));
    const errors = results.map((r) => r?.error).filter((e): e is string => Boolean(e));
    if (errors.length > 0 && rows.length === 0) throw new Error(errors[0]);
    return { rows, errors, from, latest };
  }, []);

  const { data, error, loading, updatedAt, refresh } = usePolling(loader, 10_000, isConfigured());

  return (
    <div className="space-y-5">
      <header className="flex items-center justify-between gap-3">
        <div>
          <h1 className="text-2xl font-bold">Activity</h1>
          <p className="mt-1 text-sm text-zinc-500">Correlated on-chain events with explorer links.</p>
        </div>
        <button
          type="button"
          onClick={refresh}
          className="rounded-lg border border-zinc-300 px-3 py-2 text-sm dark:border-zinc-700"
        >
          Refresh
        </button>
      </header>

      {error ? <Banner kind="error">Cannot read chain state: {error}</Banner> : null}
      {data?.errors.length ? (
        <Banner kind="warn">Some log reads failed or were throttled: {data.errors.join("; ")}. Showing partial results.</Banner>
      ) : null}

      <Panel
        title="Indexed range"
        note={loading ? "loading…" : updatedAt ? new Date(updatedAt).toLocaleTimeString() : undefined}
      >
        <div className="grid gap-3 sm:grid-cols-3">
          <Stat label="From block" value={data ? data.from.toString() : "—"} />
          <Stat label="Latest block" value={data ? data.latest.toString() : "—"} />
          <Stat label="Events shown" value={data ? String(data.rows.length) : "—"} />
        </div>
        <p className="mt-3 text-xs text-zinc-500">
          Reads are bounded by the deployment block and chunked; partial results are labelled rather than hidden.
        </p>
      </Panel>

      <Panel title="Recent events">
        {data && data.rows.length === 0 ? <p className="text-sm text-zinc-500">No events in the indexed range.</p> : null}
        <ul className="divide-y divide-zinc-100 dark:divide-zinc-800">
          {(data?.rows ?? []).map((row, index) => (
            <li key={`${row.txHash}-${index}`} className="grid gap-2 py-3 sm:grid-cols-[150px_110px_1fr]">
              <div className="text-sm font-medium">{row.label}</div>
              <div className="text-xs text-zinc-500">block {row.blockNumber.toString()}</div>
              <div className="flex flex-wrap gap-x-4 gap-y-1 text-xs font-mono">
                {Object.entries(row.args).map(([key, value]) => (
                  <span key={key}>
                    <span className="font-sans text-zinc-400">{key}:</span> {text(value)}
                  </span>
                ))}
                <a className="underline" href={txUrl(row.txHash)} target="_blank" rel="noreferrer">
                  tx {shortAddress(row.txHash)}
                </a>
                <a className="underline" href={addressUrl(row.address)} target="_blank" rel="noreferrer">
                  contract {shortAddress(row.address)}
                </a>
              </div>
            </li>
          ))}
        </ul>
      </Panel>

      <Panel title="Automation health" note="external dependencies">
        <ul className="space-y-2 text-sm text-zinc-600 dark:text-zinc-400">
          <li>Oracle freshness: unknown from the browser when no public payload is published; the UI never signs automation.</li>
          <li>
            Reactive contract (Lasna): <span className="font-mono">{addresses.reactive ?? "not configured"}</span>
          </li>
          <li>
            Callback dispatcher (Unichain Sepolia):{" "}
            <span className="font-mono">{addresses.callback ?? "not configured"}</span>
          </li>
          <li>Lasna gas reserve and callback debt: not readable from this chain; check the Reactive explorer.</li>
          <li>Pending venue execution: shown as pending request IDs on the LP page until the venue confirms.</li>
          <li>A disconnected browser does not stop automation — no foreground process is part of the system.</li>
        </ul>
      </Panel>
    </div>
  );
}

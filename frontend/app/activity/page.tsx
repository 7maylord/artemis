"use client";

import { useCallback } from "react";
import { parseAbiItem } from "viem";
import type { Address } from "viem";
import { fetchLogsBounded } from "@/lib/client";
import { addressUrl, addresses, deploymentBlock, isConfigured, shortAddress, txUrl } from "@/lib/config";
import { usePolling } from "@/lib/hooks";
import { fetchAttempts, explorerTx, type Attempt } from "@/lib/attempts";
import { formatWad } from "@/lib/useArtemis";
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
    // 4 x 1000-block chunks are read upward from `from`; end the window at head so the newest events show.
    const window = 3_999n;
    const floor = latest > window ? latest - window : 0n;
    const from = deploymentBlock > 0 && BigInt(deploymentBlock) > floor ? BigInt(deploymentBlock) : floor;

    // Sequential (not Promise.all) to avoid bursting the RPC and triggering `429`.
    const results: Array<{ rows: Row[]; error: string | null } | null> = [];
    for (const def of eventDefs) {
      const address = addresses[def.key];
      if (!address) {
        results.push(null);
        continue;
      }
      const page = await fetchLogsBounded({
        address,
        event: parseAbiItem(def.signature) as ReturnType<typeof parseAbiItem> as never,
        fromBlock: from,
        toBlock: latest,
        chunkSize: 1_000,
        maxChunks: 4,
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
      results.push({ rows, error: page.error });
    }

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
          <h1 className="page-title">Activity</h1>
          <p className="mt-1 text-sm text-mute">Correlated on-chain events with explorer links.</p>
        </div>
        <button
          type="button"
          onClick={refresh}
          className="btn btn-sm"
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
        <p className="mt-3 text-sm text-mute">
          Reads are bounded by the deployment block and chunked; partial results are labelled rather than hidden.
        </p>
      </Panel>

      <Panel title="Recent events">
        {data && data.rows.length === 0 ? <p className="text-sm text-mute">No events in the indexed range.</p> : null}
        <ul className="divide-y divide-line">
          {(data?.rows ?? []).map((row, index) => (
            <li key={`${row.txHash}-${index}`} className="grid gap-2 py-3 sm:grid-cols-[150px_110px_1fr]">
              <div className="text-sm font-medium">{row.label}</div>
              <div className="text-sm text-mute">block {row.blockNumber.toString()}</div>
              <div className="flex flex-wrap gap-x-4 gap-y-1 text-xs font-mono">
                {Object.entries(row.args).map(([key, value]) => (
                  <span key={key}>
                    <span className="font-sans text-mute">{key}:</span> {text(value)}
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

      <AttemptsPanel />

      <Panel title="Automation health" note="external dependencies">
        <ul className="space-y-2 text-sm text-mute">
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


function seconds(from: bigint | null, to: bigint | null): string {
  if (from === null || to === null || to < from) return "—";
  return `${(to - from).toString()}s`;
}

function AttemptsPanel() {
  const { data, error, loading } = usePolling<Attempt[]>(fetchAttempts, 12_000, isConfigured());
  return (
    <Panel title="Hedge attempts" note="signal-time inventory used for unhedged estimates">
      {error ? <Banner kind="warn">Could not load attempt data: {error}</Banner> : null}
      {loading && !data ? <p className="text-sm text-mute">Loading attempts…</p> : null}
      {data && data.length === 0 ? <p className="text-sm text-mute">No hedge attempts indexed yet.</p> : null}
      <div className="overflow-x-auto">
        <table className="w-full text-left text-xs [&_td]:pr-4 [&_th]:pr-4">
          <thead className="text-mute">
            <tr>
              <th className="py-2">Request</th>
              <th>Target</th>
              <th>Confirmed</th>
              <th>Unhedged signal → confirm</th>
              <th>Critical</th>
              <th>origin→react</th>
              <th>react→callback</th>
              <th>callback→confirm</th>
              <th>End-to-end</th>
              <th>Evidence</th>
            </tr>
          </thead>
          <tbody className="font-mono">
            {(data ?? []).map((a) => (
              <tr key={a.requestId.toString()} className="border-t border-line">
                <td className="py-2">{a.requestId.toString() || "—"}</td>
                <td>{a.targetWad === null ? "—" : formatWad(a.targetWad)}</td>
                <td>{a.confirmedWad === null ? "pending" : formatWad(a.confirmedWad)}</td>
                <td>
                  {a.unhedgedAtSignal === null ? "—" : formatWad(a.unhedgedAtSignal)}
                  {" → "}
                  {a.unhedgedAtConfirmation === null ? "—" : formatWad(a.unhedgedAtConfirmation)}
                </td>
                <td>{a.criticalDrift ? "yes" : "no"}</td>
                <td>{seconds(a.originTime, a.reactTime)}</td>
                <td>{seconds(a.reactTime, a.callbackTime)}</td>
                <td>{seconds(a.callbackTime, a.confirmedTime)}</td>
                <td>{seconds(a.originTime, a.confirmedTime)}</td>
                <td>
                  <a className="underline" href={explorerTx(a.callbackTx)} target="_blank" rel="noreferrer">callback</a>{" "}
                  <a className="underline" href={explorerTx(a.confirmedTx)} target="_blank" rel="noreferrer">confirm</a>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <p className="mt-3 text-sm text-mute">
        Timestamps come from three chains and are not clock-synchronised. These are observations, not a latency SLA.
        Unhedged-at-confirmation is measured against signal-time inventory.
      </p>
    </Panel>
  );
}

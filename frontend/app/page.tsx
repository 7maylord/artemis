"use client";

import { addresses, isConfigured } from "@/lib/config";
import { useSnapshot, formatUsdc, formatWad } from "@/lib/useArtemis";
import { useWalletContext } from "@/components/WalletProvider";
import { Banner, Panel, Stat } from "@/components/ui";

export default function Overview() {
  const { account } = useWalletContext();
  const { data, error, loading, updatedAt, refresh } = useSnapshot(account, isConfigured());

  return (
    <div className="space-y-5">
      <header>
        <h1 className="text-2xl font-bold">Strategy overview</h1>
        <p className="mt-1 text-sm text-zinc-500">
          Managed Uniswap v4 LP exposure with an absolute-target hedge and capped underwriter coverage.
        </p>
      </header>

      {error ? (
        <Banner kind="error">
          Cannot establish current state: {error}{" "}
          <button type="button" className="underline" onClick={refresh}>
            retry
          </button>
        </Banner>
      ) : null}

      <Panel title="Epoch" note={loading ? "loading…" : updatedAt ? new Date(updatedAt).toLocaleTimeString() : undefined}>
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Stat label="Epoch" value={data ? String(data.epochId) : "—"} />
          <Stat label="State" value={data?.stateLabel ?? "—"} />
          <Stat label="Principal" value={data ? formatUsdc(data.totalPrincipal) : "—"} unit="USDC" />
          <Stat label="Distributable" value={data ? formatUsdc(data.distributable) : "—"} unit="USDC" />
        </div>
      </Panel>

      <div className="grid gap-5 lg:grid-cols-2">
        <Panel title="Hedge exposure">
          <div className="grid gap-3 sm:grid-cols-2">
            <Stat label="Target" value={data ? formatWad(data.requestedExposure) : "—"} unit="ETH" />
            <Stat label="Confirmed" value={data ? formatWad(data.confirmedExposure) : "—"} unit="ETH" />
            <Stat label="Pending request" value={data ? String(data.pendingRequestId) : "—"} />
            <Stat label="Signals paused" value={data ? String(data.adapterPaused) : "—"} />
          </div>
          <p className="mt-3 text-xs text-zinc-500">
            Confirmed exposure is read from the venue, never inferred from a submitted order.
          </p>
        </Panel>

        <Panel title="Coverage reserve">
          <div className="grid gap-3 sm:grid-cols-2">
            <Stat label="Policy maximum" value={data ? formatUsdc(data.policyMaxPayout) : "—"} unit="USDC" />
            <Stat label="Reserved" value={data ? formatUsdc(data.policyReserved) : "—"} unit="USDC" />
            <Stat label="Claims paid" value={data ? formatUsdc(data.claimsPaid) : "—"} unit="USDC" />
            <Stat label="Premiums earned" value={data ? formatUsdc(data.premiumEarned) : "—"} unit="USDC" />
          </div>
          <p className="mt-3 text-xs text-zinc-500">
            Withdrawals and deposits are frozen while a policy is active: {data ? String(data.underwriterFrozen) : "—"}
            {data?.insolvent ? " · INSOLVENT — exits and claims halted" : ""}
          </p>
        </Panel>
      </div>

      <Panel title="Contracts">
        <dl className="grid gap-2 text-xs sm:grid-cols-2">
          {Object.entries(addresses).map(([name, value]) => (
            <div key={name} className="flex justify-between gap-3 border-b border-zinc-100 py-1 dark:border-zinc-800">
              <dt className="text-zinc-500">{name}</dt>
              <dd className="truncate font-mono">{value ?? "not configured"}</dd>
            </div>
          ))}
        </dl>
      </Panel>
    </div>
  );
}

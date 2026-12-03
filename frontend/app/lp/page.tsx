"use client";

import { useState } from "react";
import { calldata } from "@/lib/actions";
import { addresses, fixturesEnabled, isConfigured, txUrl } from "@/lib/config";
import { formatUsdc, formatWad, useSnapshot } from "@/lib/useArtemis";
import { useWalletContext } from "@/components/WalletProvider";
import { Banner, FixtureBadge, Panel, Stat } from "@/components/ui";
import { EpochTrack } from "@/components/EpochTrack";

export default function LpPage() {
  const wallet = useWalletContext();
  const { data, error, refresh } = useSnapshot(wallet.account, isConfigured());
  const [amount, setAmount] = useState("100");
  const [busy, setBusy] = useState<string | null>(null);

  const units = (value: string) => {
    try {
      return BigInt(Math.round(Number(value) * 1_000_000));
    } catch {
      return 0n;
    }
  };
  const value = units(amount);

  async function act(label: string, to: `0x${string}` | null, data: `0x${string}`) {
    if (!to) return;
    setBusy(label);
    const hash = await wallet.send(to, data, label);
    setBusy(null);
    if (hash) refresh();
  }

  const canEnroll = data?.stateLabel === "Enrolling";
  const canRedeem = data?.stateLabel === "Settled" && (data?.entitlement ?? 0n) > 0n;

  return (
    <div className="space-y-5">
      <header className="flex items-center gap-3">
        <h1 className="page-title">LP desk</h1>
        {fixturesEnabled ? <FixtureBadge /> : null}
      </header>
      <p className="max-w-2xl text-mute">
        Deposit USDC while an epoch is enrolling. Artemis puts it to work as concentrated liquidity, hedges most of the
        ETH price risk, and you withdraw your share after settlement. Approve first, then enroll.
      </p>
      <EpochTrack state={data?.stateLabel} epoch={data?.epochId} compact />

      {error ? <Banner kind="error">Cannot read contract state: {error}</Banner> : null}
      {data?.stateLabel === "Active" ? (
        <Banner kind="info">Epoch is active. Enrollment is closed until settlement completes.</Banner>
      ) : null}
      {data?.adapterPaused ? (
        <Banner kind="info">Hedge signals are halted for close/settlement. No new short can be opened by automation.</Banner>
      ) : null}

      <div className="grid gap-5 lg:grid-cols-2">
        <Panel title="Entry terms & position">
          <div className="grid gap-3 sm:grid-cols-2">
            <Stat label="Entry price" value={data ? formatWad(data.entryPriceWad) : "—"} unit="USDC/ETH" />
            <Stat label="LP allocation" value={data ? formatUsdc(data.lpAllocation) : "—"} unit="USDC" />
            <Stat label="Hedge margin" value={data ? formatUsdc(data.marginAllocation) : "—"} unit="USDC" />
            <Stat label="Coverage limit" value={data ? formatUsdc(data.policyMaxPayout) : "—"} unit="USDC" />
          </div>
        </Panel>

        <Panel title="Hedge target">
          <div className="grid gap-3 sm:grid-cols-2">
            <Stat label="Requested" value={data ? formatWad(data.requestedExposure) : "—"} unit="ETH" />
            <Stat label="Confirmed" value={data ? formatWad(data.confirmedExposure) : "—"} unit="ETH" />
            <Stat label="Pending request ID" value={data ? String(data.pendingRequestId) : "—"} />
            <Stat label="Epoch state" value={data?.stateLabel ?? "—"} />
          </div>
        </Panel>
      </div>

      <Panel title="Enrollment" note="Amounts in USDC (6 decimals)">
        <div className="flex flex-wrap items-end gap-3">
          <label className="flex flex-col gap-1 text-sm">
            Amount
            <input
              type="number"
              min="0"
              step="0.01"
              value={amount}
              onChange={(event) => setAmount(event.target.value)}
              className="field"
            />
          </label>
          <button
            type="button"
            disabled={!wallet.account || !canEnroll || value <= 0n || busy !== null}
            onClick={() => void act("Approve USDC", addresses.usdc, calldata.approve(addresses.lpVault!, value))}
            className="btn"
          >
            {busy === "Approve USDC" ? "Submitting…" : "1. Approve"}
          </button>
          <button
            type="button"
            disabled={!wallet.account || !canEnroll || value <= 0n || busy !== null}
            onClick={() => void act("LP enroll", addresses.lpVault, calldata.enroll(value))}
            className="btn btn-primary"
          >
            {busy === "LP enroll" ? "Submitting…" : "2. Enroll"}
          </button>
          <button
            type="button"
            disabled={!wallet.account || !canEnroll || busy !== null}
            onClick={() => void act("Cancel enrollment", addresses.lpVault, calldata.cancelEnrollment())}
            className="btn btn-warn"
          >
            Cancel enrollment
          </button>
        </div>
        <div className="mt-4 grid gap-3 sm:grid-cols-3">
          <Stat label="Your escrow" value={data ? formatUsdc(data.usdcAllowance) : "—"} unit="allowance" />
          <Stat label="Your USDC" value={data ? formatUsdc(data.usdcBalance) : "—"} />
          <Stat label="Epoch escrow total" value={data ? formatUsdc(data.pendingEnrollment) : "—"} unit="USDC" />
        </div>
        <p className="mt-3 text-sm text-mute">
          Approval is a separate transaction. A replaced or rejected transaction keeps its hash in the activity list;
          refresh reads the authoritative contract state.
        </p>
      </Panel>

      <Panel title="Settlement & redemption">
        <div className="grid gap-3 sm:grid-cols-3">
          <Stat label="Estimated entitlement" value={data ? formatUsdc(data.entitlement) : "—"} unit="USDC" />
          <Stat label="Final distributable" value={data ? formatUsdc(data.distributable) : "—"} unit="USDC" />
          <Stat label="Already redeemed" value={data ? formatUsdc(data.redeemed) : "—"} unit="USDC" />
        </div>
        <button
          type="button"
          disabled={!wallet.account || !canRedeem || busy !== null}
          onClick={() => void act("LP redeem", addresses.lpVault, calldata.redeemLp(BigInt(data?.epochId ?? 0)))}
          className="mt-4 btn btn-primary"
        >
          {busy === "LP redeem" ? "Submitting…" : "Redeem settled proceeds"}
        </button>
        <p className="mt-3 text-sm text-mute">
          Entitlement is an estimate from stored per-share values; the final amount is whatever the contract reports
          after settlement.
        </p>
      </Panel>

      {wallet.pending.length > 0 ? (
        <div className="text-sm text-mute">
          Recent hashes: {wallet.pending.map((tx) => <a key={tx.hash} className="mr-3 underline" href={txUrl(tx.hash)} target="_blank" rel="noreferrer">{tx.label}</a>)}
        </div>
      ) : null}
    </div>
  );
}

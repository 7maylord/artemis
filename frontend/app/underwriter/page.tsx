"use client";

import { useState } from "react";
import { calldata } from "@/lib/actions";
import { addresses, fixturesEnabled, isConfigured } from "@/lib/config";
import { formatUsdc, useSnapshot } from "@/lib/useArtemis";
import { useWalletContext } from "@/components/WalletProvider";
import { Banner, FixtureBadge, Panel, Stat } from "@/components/ui";
import { EpochTrack } from "@/components/EpochTrack";

export default function UnderwriterPage() {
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

  const frozen = data?.underwriterFrozen ?? false;

  return (
    <div className="space-y-5">
      <header className="flex items-center gap-3">
        <h1 className="page-title">Underwriter desk</h1>
        {fixturesEnabled ? <FixtureBadge /> : null}
      </header>
      <p className="max-w-2xl text-mute">
        Underwriters fund the reserve that pays liquidity providers if their position ends behind simply holding, up
        to a cap. You earn the premium; your deposit is frozen while an epoch is active.
      </p>
      <EpochTrack state={data?.stateLabel} epoch={data?.epochId} compact />

      {error ? <Banner kind="error">Cannot read contract state: {error}</Banner> : null}
      {frozen ? (
        <Banner kind="warn">
          Operations are frozen while the active policy has liabilities. Deposits and redemptions return zero from{" "}
          <code>maxDeposit</code>/<code>maxRedeem</code>; this is intentional so ordinary withdrawals cannot spend
          reserved capital.
        </Banner>
      ) : null}
      {data?.insolvent ? (
        <Banner kind="error">Insolvency flag is set: exits and claims are halted. Recovery is not yet automated.</Banner>
      ) : null}

      <Panel title="Capital & liabilities">
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Stat label="Total reserved" value={data ? formatUsdc(data.totalReserved) : "—"} unit="USDC" />
          <Stat label="Policy reserve" value={data ? formatUsdc(data.policyReserved) : "—"} unit="USDC" />
          <Stat label="Earned premiums" value={data ? formatUsdc(data.premiumEarned) : "—"} unit="USDC" />
          <Stat label="Pending premiums" value={data ? formatUsdc(data.premiumPending) : "—"} unit="USDC" />
          <Stat label="Claims paid" value={data ? formatUsdc(data.claimsPaid) : "—"} unit="USDC" />
          <Stat label="Policy maximum" value={data ? formatUsdc(data.policyMaxPayout) : "—"} unit="USDC" />
          <Stat label="Your shares" value={data ? formatUsdc(data.underwriterShares) : "—"} />
          <Stat label="Vault frozen" value={data ? String(frozen) : "—"} />
        </div>
      </Panel>

      <div className="grid gap-5 lg:grid-cols-2">
        <Panel title="Deposit" note="Disabled while frozen">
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
              disabled={!wallet.account || frozen || value <= 0n || busy !== null}
              onClick={() => void act("Approve USDC (underwriter)", addresses.usdc, calldata.approve(addresses.underwriter!, value))}
              className="btn"
            >
              1. Approve
            </button>
            <button
              type="button"
              disabled={!wallet.account || frozen || value <= 0n || busy !== null}
              onClick={() =>
                void act(
                  "Underwriter deposit",
                  addresses.underwriter,
                  calldata.underwriterDeposit(value, wallet.account!),
                )
              }
              className="btn btn-primary"
            >
              2. Deposit
            </button>
          </div>
          <p className="mt-3 text-sm text-mute">
            Share price uses a virtual offset so a direct token donation cannot inflate your shares.
          </p>
        </Panel>

        <Panel title="Redeem" note="Shares are USDC-denominated">
          <div className="grid gap-3 sm:grid-cols-2">
            <Stat label="Max redeem" value={data ? formatUsdc(data.maxRedeem) : "—"} unit="assets" />
            <Stat label="Max deposit" value={data ? formatUsdc(data.maxDeposit) : "—"} unit="assets" />
          </div>
          <button
            type="button"
            disabled={!wallet.account || frozen || (data?.underwriterShares ?? 0n) <= 0n || busy !== null}
            onClick={() =>
              void act(
                "Underwriter redeem",
                addresses.underwriter,
                calldata.underwriterRedeem(data?.underwriterShares ?? 0n, wallet.account!, wallet.account!),
              )
            }
            className="mt-4 btn btn-primary"
          >
            Redeem all shares
          </button>
        </Panel>
      </div>
    </div>
  );
}

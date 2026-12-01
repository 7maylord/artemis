"use client";

import { useState } from "react";
import { addresses, fixturesEnabled, isConfigured, shortAddress, txUrl } from "@/lib/config";
import { approveSpend, mintTestToken, triggerHedgeSignal, type DemoPoolKey } from "@/lib/demo";
import { formatWad, useSnapshot } from "@/lib/useArtemis";
import { useWalletContext } from "@/components/WalletProvider";
import { Banner, FixtureBadge, Panel, Stat } from "@/components/ui";

const POOL_SWAP_TEST = addresses.poolSwapTest;
const MINT_AMOUNT = 1_000_000_000n; // 1,000 test USDC (6 decimals)
const SWAP_USDC = 20_000_000n; // 20 USDC notional to cross the 2% drift band

export default function DemoPage() {
  const wallet = useWalletContext();
  const { data, error, refresh } = useSnapshot(wallet.account, isConfigured());
  const [busy, setBusy] = useState<string | null>(null);
  const [lastHash, setLastHash] = useState<string | null>(null);

  async function send(label: string, to: `0x${string}` | null, calldata: `0x${string}`) {
    if (!to || !wallet.account) return;
    setBusy(label);
    const hash = await wallet.send(to, calldata, label);
    setBusy(null);
    if (hash) {
      setLastHash(hash);
      refresh();
    }
  }

  // The managed pool orders currencies by address. VETH (0x147B…) sorts before
  // USDC (0xFc56…); the hook address comes from config.
  const key: DemoPoolKey | null =
    addresses.veth && addresses.usdc && addresses.hook
      ? {
          currency0: addresses.veth,
          currency1: addresses.usdc,
          fee: 3000,
          tickSpacing: 60,
          hooks: addresses.hook,
        }
      : null;

  const canMint = Boolean(wallet.account && addresses.usdc);
  const canTrigger = Boolean(wallet.account && addresses.usdc && POOL_SWAP_TEST && key);

  return (
    <div className="space-y-5">
      <header className="flex items-center gap-3">
        <h1 className="text-2xl font-bold">Live strategy demo</h1>
        {fixturesEnabled ? <FixtureBadge /> : null}
      </header>

      <Banner kind="warn">
        These are <strong>manual, user-driven transactions</strong> on Unichain Sepolia with mock assets. They create
        conditions for the automation; they are not the automation itself. Reactive Omni still executes the hedge.
      </Banner>

      <Panel title="Wallet & state" note="read from contracts">
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Stat label="Wallet" value={shortAddress(wallet.account)} />
          <Stat label="Account" value={shortAddress(wallet.account)} />
          <Stat label="Epoch" value={data ? String(data.epochId) : "—"} />
          <Stat label="Epoch state" value={data?.stateLabel ?? "—"} />
          <Stat label="Hedge target" value={data ? formatWad(data.requestedExposure) : "—"} unit="ETH" />
          <Stat label="Confirmed" value={data ? formatWad(data.confirmedExposure) : "—"} unit="ETH" />
          <Stat label="Pending request" value={data ? String(data.pendingRequestId) : "—"} />
          <Stat label="Signals paused" value={data ? String(data.adapterPaused) : "—"} />
        </div>
        {error ? <p className="mt-3 text-sm text-red-600">State error: {error}</p> : null}
      </Panel>

      <Panel title="1. Mint test USDC" note="permissionless mock faucet">
        <p className="mb-4 text-sm text-zinc-600 dark:text-zinc-400">
          The venue&apos;s mock USDC has an ungated <code>mint(address,uint256)</code>. Anyone can fund a test wallet;
          these tokens have no value.
        </p>
        <button
          type="button"
          disabled={!canMint || busy !== null}
          onClick={() =>
            send(
              "Mint test USDC",
              addresses.usdc,
              mintTestToken(addresses.usdc!, wallet.account!, MINT_AMOUNT),
            )
          }
          className="rounded-lg bg-zinc-900 px-4 py-2 text-sm text-white disabled:opacity-40 dark:bg-white dark:text-zinc-900"
        >
          {busy === "Mint test USDC" ? "Submitting…" : "Mint 1,000 USDC"}
        </button>
        <p className="mt-3 text-xs text-zinc-500">
          Token: <span className="font-mono">{shortAddress(addresses.usdc)}</span>
        </p>
      </Panel>

      <Panel title="2. Trigger a hedge signal" note="real PoolManager swap">
        <p className="mb-4 text-sm text-zinc-600 dark:text-zinc-400">
          Swapping USDC into the managed pool moves the LP position&apos;s ETH exposure. When the change exceeds the
          epoch&apos;s 2% drift band, <code>ArtemisHook</code> emits a bounded target. Reactive relays it; the callback
          opens the short on UniPerp. Requires USDC and an active epoch with no outstanding request.
        </p>
        <div className="flex flex-wrap items-center gap-3">
          <button
            type="button"
            disabled={!canTrigger || busy !== null || data?.pendingRequestId !== 0 || data?.adapterPaused !== false}
            onClick={async () => {
              if (!key || !addresses.usdc || !POOL_SWAP_TEST) return;
              setBusy("Approve swap");
              const approval = await wallet.send(
                addresses.usdc,
                approveSpend(addresses.usdc, POOL_SWAP_TEST, SWAP_USDC),
                "Approve swap USDC",
              );
              if (!approval) {
                setBusy(null);
                return;
              }
              setBusy("Trigger signal");
              const hash = await wallet.send(
                POOL_SWAP_TEST,
                triggerHedgeSignal(POOL_SWAP_TEST, key, SWAP_USDC),
                "Trigger hedge signal",
              );
              setBusy(null);
              if (hash) {
                setLastHash(hash);
                refresh();
              }
            }}
            className="rounded-lg bg-zinc-900 px-4 py-2 text-sm text-white disabled:opacity-40 dark:bg-white dark:text-zinc-900"
          >
            {busy === "Trigger signal" || busy === "Approve swap" ? "Submitting…" : "Swap 20 USDC → hedge signal"}
          </button>
          <button
            type="button"
            onClick={refresh}
            className="rounded-lg border border-zinc-300 px-4 py-2 text-sm dark:border-zinc-700"
          >
            Refresh state
          </button>
        </div>
        {data && data.pendingRequestId !== 0 ? (
          <p className="mt-3 text-sm text-amber-700 dark:text-amber-300">
            A hedge request is still pending. Wait for the venue confirmation before triggering another signal.
          </p>
        ) : null}
        {lastHash ? (
          <p className="mt-3 text-xs">
            Last transaction:{" "}
            <a className="underline" href={txUrl(lastHash)} target="_blank" rel="noreferrer">
              {shortAddress(lastHash)}
            </a>
          </p>
        ) : null}
        <p className="mt-3 text-xs text-zinc-500">
          Pool swap helper: <span className="font-mono">{shortAddress(POOL_SWAP_TEST)}</span> · Hook:{" "}
          <span className="font-mono">{shortAddress(addresses.hook)}</span>
        </p>
      </Panel>

      <Panel title="What to verify" note="end-to-end evidence">
        <ol className="list-inside list-decimal space-y-1 text-sm text-zinc-600 dark:text-zinc-400">
          <li>The swap transaction emits <code>HedgeTargetSet</code> — see Activity.</li>
          <li>Reactive posts a callback on Unichain Sepolia; the adapter opens a short.</li>
          <li>Confirmed exposure updates from the venue&apos;s actual position and matches Activity.</li>
          <li>The hook latch clears, so the next swap can emit a fresh target.</li>
        </ol>
      </Panel>
    </div>
  );
}

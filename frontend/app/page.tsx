"use client";

import Link from "next/link";
import { addresses, isConfigured } from "@/lib/config";
import { useSnapshot, formatUsdc, formatWad } from "@/lib/useArtemis";
import { useWalletContext } from "@/components/WalletProvider";
import { Banner, Panel, Stat } from "@/components/ui";
import { EpochTrack } from "@/components/EpochTrack";
import { MoonDial } from "@/components/MoonDial";

const PATH = [
  ["A swap moves the pool price", "Any trade in the managed Uniswap v4 pool changes how much ETH the position holds."],
  ["The hook sets a new hedge target", "It works out the position's ETH, aims to offset 65% of it, and speaks up only when the target has drifted more than 2% and a minute has passed."],
  ["Reactive Network notices", "A contract on Reactive's own chain watches for that signal, so no Artemis server has to."],
  ["It calls back on Unichain", "Reactive delivers the instruction to a callback contract that only it is allowed to call."],
  ["The adapter resizes the short", "The callback asks the adapter to open, grow or shrink an ETH short on the UniPerp venue, within price and margin limits."],
  ["The venue is asked what really happened", "The hedge counts as confirmed only once the venue's actual position matches. Orders that don't land expire."],
  ["The hook is released", "With the request settled, the hook is free to signal again."],
] as const;

const GLOSSARY = [
  ["Liquidity provider (LP)", "Someone who puts tokens into a trading pool and earns fees from the trades that pass through it."],
  ["Concentrated range", "The price band your liquidity works inside. It earns more fees there, but swaps your tokens as the price moves across it."],
  ["Exposure", "How much ETH the position holds right now. If ETH falls 10%, that much ETH is worth 10% less."],
  ["Hedge / short", "A bet that profits when ETH falls. Held alongside the position, it cancels part of the position's ETH price risk."],
  ["Epoch", "One round of the strategy, from enrolment to payout. Everyone in an epoch shares the same terms."],
  ["Underwriter", "Someone who supplies a reserve that pays out if the LPs end up worse off than holding, in exchange for a premium."],
  ["Coverage", "Artemis covers 35% of the gap between holding and what the position returned, capped at 5% of the LP capital."],
  ["Drift band", "How far the ideal hedge can move from the current one before Artemis bothers to change it (2%), so it does not trade on noise."],
] as const;

export default function Overview() {
  const { account } = useWalletContext();
  const { data, error, loading, updatedAt, refresh } = useSnapshot(account, isConfigured());

  return (
    <div className="space-y-12">
      <section className="space-y-5 pt-2">
        <h1 className="max-w-3xl text-[clamp(2rem,5vw,3.4rem)] font-bold">
          Earn from providing liquidity while Artemis hedges most of the ETH price risk.
        </h1>
        <p className="max-w-2xl text-xl text-mute">
          Providing liquidity pays fees, but it quietly turns you into a bet on ETH&apos;s price. Artemis watches the
          position, opens an offsetting short for you, and keeps a small reserve for what the hedge can&apos;t catch.
        </p>
        <div className="flex flex-wrap gap-3">
          <Link href="/lp" className="btn btn-primary">Provide liquidity</Link>
          <Link href="/underwriter" className="btn">Fund the reserve</Link>
          <Link href="/demo" className="btn">Try the live demo</Link>
        </div>
      </section>

      <MoonDial />

      <section className="grid gap-8 md:grid-cols-3" aria-label="The idea in three parts">
        <div className="prose-body">
          <h2 className="text-xl font-semibold">The problem</h2>
          <p className="mt-2 text-mute">
            A liquidity position sells ETH as the price rises and buys it as the price falls. You end up holding
            the wrong amount at the wrong time, and often finish behind someone who just held.
          </p>
        </div>
        <div className="prose-body">
          <h2 className="text-xl font-semibold">The hedge</h2>
          <p className="mt-2 text-mute">
            Artemis keeps a short ETH position on UniPerp sized to 65% of what your position holds, and resizes
            it automatically as the pool moves. The crescent in the dial above is the risk that is left.
          </p>
        </div>
        <div className="prose-body">
          <h2 className="text-xl font-semibold">The backstop</h2>
          <p className="mt-2 text-mute">
            Underwriters lock a reserve before the epoch starts. If the position still ends behind holding, the
            reserve pays 35% of the gap, up to 5% of the capital, and underwriters keep the premium.
          </p>
        </div>
      </section>

      {error ? (
        <Banner kind="error">
          Cannot establish current state: {error}{" "}
          <button type="button" className="underline" onClick={refresh}>
            retry
          </button>
        </Banner>
      ) : null}

      <EpochTrack state={data?.stateLabel} epoch={data?.epochId} />

      <section className="space-y-4">
        <h2 className="text-2xl font-semibold">Who does what</h2>
        <dl className="divide-y divide-line border-y border-line">
          {[
            ["You, as a liquidity provider", "Deposit USDC during enrolment and withdraw your share once the epoch settles. Nothing else to manage.", "/lp", "Open the LP desk"],
            ["You, as an underwriter", "Deposit USDC into the reserve and earn the premium. In exchange the reserve may pay a capped claim, and your money is frozen during an epoch.", "/underwriter", "Open the underwriter desk"],
            ["The automation", "Reactive Network watches the pool and instructs Unichain. There is no keeper, bot or admin pressing buttons during an epoch.", "/activity", "See what it has done"],
          ].map(([who, what, href, cta]) => (
            <div key={who} className="grid gap-2 py-4 sm:grid-cols-[14rem_1fr_auto] sm:items-baseline sm:gap-6">
              <dt className="text-lg font-semibold">{who}</dt>
              <dd className="text-mute">{what}</dd>
              <dd>
                <Link href={href} className="font-semibold underline underline-offset-4">{cta}</Link>
              </dd>
            </div>
          ))}
        </dl>
      </section>

      <section className="space-y-4">
        <h2 className="text-2xl font-semibold">What happens after a swap</h2>
        <p className="max-w-2xl text-mute">
          The hedge is a chain of small, checkable steps across two networks. Each step only trusts the one before it.
        </p>
        <ol className="grid gap-x-10 gap-y-5 md:grid-cols-2">
          {PATH.map(([title, body], index) => (
            <li key={title} className="grid grid-cols-[2rem_1fr] gap-3">
              <span className="stat-num flex h-8 w-8 items-center justify-center rounded-full border border-ink text-sm">{index + 1}</span>
              <div>
                <h3 className="text-base font-semibold">{title}</h3>
                <p className="text-[0.95rem] leading-snug text-mute">{body}</p>
              </div>
            </li>
          ))}
        </ol>
        <div className="rounded-md bg-night p-5 text-moon">
          <div className="flex flex-wrap items-baseline justify-between gap-2">
            <h3 className="text-lg font-semibold">The hedge right now</h3>
            <span className="text-sm text-moon/65">{loading ? "reading the chain…" : updatedAt ? `updated ${new Date(updatedAt).toLocaleTimeString()}` : ""}</span>
          </div>
          <div className="mt-3 grid gap-4 sm:grid-cols-3">
            <div>
              <div className="text-sm text-moon/70">Hedge the strategy wants</div>
              <div className="stat-num text-2xl text-ember">{data ? formatWad(data.requestedExposure) : "—"} ETH</div>
            </div>
            <div>
              <div className="text-sm text-moon/70">Hedge the venue confirms</div>
              <div className="stat-num text-2xl text-hedge">{data ? formatWad(data.confirmedExposure) : "—"} ETH</div>
            </div>
            <div>
              <div className="text-sm text-moon/70">Order in flight</div>
              <div className="stat-num text-2xl">{data ? (data.pendingRequestId === 0 ? "none" : `#${data.pendingRequestId}`) : "—"}</div>
            </div>
          </div>
          <p className="mt-3 text-sm text-moon/65">A negative number is a short. Confirmed comes from the venue, never from a submitted order.</p>
        </div>
      </section>

      <section className="space-y-4" aria-labelledby="overview-h">
        <h2 id="overview-h" className="text-2xl font-semibold">Strategy overview</h2>
        <Panel title="Epoch" note={loading ? "loading…" : undefined}>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Stat label="Epoch" value={data ? String(data.epochId) : "—"} />
            <Stat label="State" value={data?.stateLabel ?? "—"} />
            <Stat label="Principal" value={data ? formatUsdc(data.totalPrincipal) : "—"} unit="USDC" />
            <Stat label="Payable to LPs" value={data ? formatUsdc(data.distributable) : "—"} unit="USDC" />
          </div>
        </Panel>
        <Panel title="Coverage reserve">
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Stat label="Most it can pay" value={data ? formatUsdc(data.policyMaxPayout) : "—"} unit="USDC" />
            <Stat label="Set aside" value={data ? formatUsdc(data.policyReserved) : "—"} unit="USDC" />
            <Stat label="Claims paid" value={data ? formatUsdc(data.claimsPaid) : "—"} unit="USDC" />
            <Stat label="Premiums earned" value={data ? formatUsdc(data.premiumEarned) : "—"} unit="USDC" />
          </div>
          <p className="mt-3 text-mute-sm">
            Reserve deposits and withdrawals are {data ? (data.underwriterFrozen ? "frozen while the policy is active" : "open") : "—"}.
            {data?.insolvent ? " The reserve is insolvent: exits and claims are halted." : ""}
          </p>
        </Panel>
      </section>

      <section className="space-y-3">
        <h2 className="text-2xl font-semibold">Words you will meet</h2>
        <div className="divide-y divide-line border-y border-line">
          {GLOSSARY.map(([term, meaning]) => (
            <details key={term} className="group py-3">
              <summary className="cursor-pointer text-base font-semibold">{term}</summary>
              <p className="mt-1 max-w-2xl text-mute">{meaning}</p>
            </details>
          ))}
        </div>
      </section>

      <details className="border-t border-line pt-4">
        <summary className="cursor-pointer text-base font-semibold">Contract addresses</summary>
        <dl className="mt-3 grid gap-x-8 text-sm sm:grid-cols-2">
          {Object.entries(addresses).map(([name, value]) => (
            <div key={name} className="flex justify-between gap-3 border-b border-line py-1">
              <dt className="text-mute">{name}</dt>
              <dd className="truncate font-mono">{value ?? "not configured"}</dd>
            </div>
          ))}
        </dl>
      </details>
    </div>
  );
}

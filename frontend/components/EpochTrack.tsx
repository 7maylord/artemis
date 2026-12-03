import { Moon } from "./Moon";

export const STAGES = [
  {
    name: "Enroll",
    state: "Enrolling",
    body: "Liquidity providers deposit USDC. Underwriters fund the cover reserve. Everything waits in escrow and can be cancelled.",
  },
  {
    name: "Activate",
    state: "Activating",
    body: "The group is locked in. Capital is split between the liquidity position and hedge margin, and the cover reserve is set aside.",
  },
  {
    name: "Hedge",
    state: "Active",
    body: "Swaps change how much ETH the position holds. Artemis automatically shorts ETH to offset 65% of it, with no operator involved.",
  },
  {
    name: "Close",
    state: "Closing",
    body: "New hedge signals stop, the short is closed, and one settlement price is recorded for everyone.",
  },
  {
    name: "Collect",
    state: "Settled",
    body: "If the position fell short of simply holding, the reserve covers part of the gap up to a cap. Everyone withdraws their share.",
  },
] as const;

const NOTES: Record<string, string> = {
  Enrolling: "You can deposit now. Nothing is locked yet.",
  Activating: "The group is being locked in. Deposits are paused for a moment.",
  Active: "The hedge is running. Deposits and withdrawals are closed until this epoch settles.",
  Closing: "The strategy is winding down. Withdrawals open once settlement finishes.",
  Settled: "This epoch is finished. You can withdraw what you are owed.",
  Cancelling: "Activation did not go through. Deposits are being refunded.",
  Refunded: "Activation was cancelled and deposits were refunded.",
};

export function EpochTrack({ state, epoch, compact = false }: { state?: string; epoch?: number; compact?: boolean }) {
  const current = STAGES.findIndex((stage) => stage.state === state);
  return (
    <section aria-label="Where this epoch is now" className="rounded-md border border-line bg-card p-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 className="text-lg font-semibold">{epoch ? `Epoch ${epoch}` : "The epoch"}: where we are now</h2>
        {state ? <span className="text-mute-sm">{NOTES[state] ?? ""}</span> : <span className="text-mute-sm">Reading the contract…</span>}
      </div>
      <ol className="mt-4 grid gap-4 sm:grid-cols-5">
        {STAGES.map((stage, index) => {
          const done = current > index;
          const here = current === index;
          return (
            <li key={stage.name} className={`flex flex-col gap-2 border-t-4 pt-3 ${here ? "border-ember" : done ? "border-hedge" : "border-line"}`} aria-current={here ? "step" : undefined}>
              <div className="flex items-center gap-2">
                <Moon lit={(index + 1) / STAGES.length} size={22} label="" />
                <span className={`text-base font-semibold ${here ? "text-ink" : "text-mute"}`}>{stage.name}</span>
                {here ? <span className="rounded-full bg-ember px-2 text-xs font-semibold text-night">you are here</span> : null}
              </div>
              {compact ? null : <p className="text-[0.95rem] leading-snug text-mute">{stage.body}</p>}
            </li>
          );
        })}
      </ol>
    </section>
  );
}

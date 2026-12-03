"use client";

import { useId, useMemo, useState } from "react";
import { Moon } from "./Moon";

// Illustration model (not live data): a $10,000 position concentrated ±20% around $2,000,
// hedged to 65% of its ETH exposure, matching the strategy's default parameters.
const ENTRY = 2000;
const LOW = 1600;
const HIGH = 2400;
const CAPITAL = 10_000;
const HEDGE = 0.65;
const MIN_P = 1200;
const MAX_P = 2800;

const L = CAPITAL / (2 * Math.sqrt(ENTRY) - ENTRY / Math.sqrt(HIGH) - Math.sqrt(LOW));

/** ETH held by a concentrated position at price p (Uniswap v3 liquidity math). */
function ethHeld(p: number): number {
  if (p >= HIGH) return 0;
  const clamped = Math.max(p, LOW);
  return L * (1 / Math.sqrt(clamped) - 1 / Math.sqrt(HIGH));
}

const W = 640;
const H = 250;
const PAD = { l: 44, r: 16, t: 14, b: 30 };
const maxEth = ethHeld(MIN_P) * 1.08;
const x = (p: number) => PAD.l + ((p - MIN_P) / (MAX_P - MIN_P)) * (W - PAD.l - PAD.r);
const y = (eth: number) => PAD.t + (1 - eth / maxEth) * (H - PAD.t - PAD.b);

function curve(scale: number): string {
  const pts: string[] = [];
  for (let p = MIN_P; p <= MAX_P; p += 20) pts.push(`${x(p).toFixed(1)},${y(ethHeld(p) * scale).toFixed(1)}`);
  return pts.join(" ");
}

export function MoonDial() {
  const id = useId();
  const [price, setPrice] = useState(1800);
  const plain = ethHeld(price);
  const guarded = plain * (1 - HEDGE);
  const perOnePct = (eth: number) => eth * price * 0.01;
  const inRange = price >= LOW && price <= HIGH;
  const fillPath = useMemo(() => `M${curve(1).split(" ").join(" L")} L${curve(1 - HEDGE).split(" ").reverse().join(" L")} Z`, []);

  return (
    <div className="rounded-md bg-night p-5 text-moon sm:p-7">
      <div className="flex flex-wrap items-baseline justify-between gap-3">
        <h2 className="text-xl font-semibold sm:text-2xl">Move the ETH price and watch the risk</h2>
        <label htmlFor={id} className="text-sm text-moon/70">
          ETH price{" "}
          <output className="stat-num ml-1 text-2xl text-moon" aria-live="polite">
            ${price.toLocaleString()}
          </output>
        </label>
      </div>

      <svg viewBox={`0 0 ${W} ${H}`} className="mt-4 w-full" role="img" aria-label="ETH price risk carried by a plain LP versus an Artemis LP across ETH prices">
        {[0, 0.5, 1].map((t) => (
          <line key={t} x1={PAD.l} x2={W - PAD.r} y1={y(maxEth * t)} y2={y(maxEth * t)} stroke="#e8eee6" strokeOpacity="0.12" />
        ))}
        <rect x={x(LOW)} y={PAD.t} width={x(HIGH) - x(LOW)} height={H - PAD.t - PAD.b} fill="#e8eee6" fillOpacity="0.05" />
        <text x={x(ENTRY)} y={PAD.t + 12} textAnchor="middle" fontSize="11" fill="#e8eee6" fillOpacity="0.55">
          range the position works in
        </text>
        <path d={fillPath} fill="#7fb8ae" fillOpacity="0.22" />
        <polyline points={curve(1)} fill="none" stroke="#d9962b" strokeWidth="2.5" />
        <polyline points={curve(1 - HEDGE)} fill="none" stroke="#7fb8ae" strokeWidth="2.5" />
        <line x1={x(price)} x2={x(price)} y1={PAD.t} y2={H - PAD.b} stroke="#e8eee6" strokeOpacity="0.6" strokeDasharray="3 4" />
        <circle cx={x(price)} cy={y(plain)} r="5" fill="#d9962b" />
        <circle cx={x(price)} cy={y(guarded)} r="5" fill="#7fb8ae" />
        {[1200, 1600, 2000, 2400, 2800].map((p) => (
          <text key={p} x={x(p)} y={H - 10} textAnchor="middle" fontSize="11" fill="#e8eee6" fillOpacity="0.55">
            ${p.toLocaleString()}
          </text>
        ))}
        <text x={PAD.l - 8} y={y(maxEth * 0.5) + 4} textAnchor="end" fontSize="11" fill="#e8eee6" fillOpacity="0.55">
          ETH
        </text>
      </svg>

      <input
        id={id}
        className="dial mt-1"
        type="range"
        min={MIN_P}
        max={MAX_P}
        step={20}
        value={price}
        onChange={(event) => setPrice(Number(event.target.value))}
        aria-label="ETH price"
      />

      <div className="mt-5 grid gap-4 sm:grid-cols-2">
        <div className="flex items-center gap-4 rounded-md bg-night-2 p-4">
          <Moon lit={plain > 0 ? 1 : 0} label="Plain liquidity provider: full moon, all price risk lit" />
          <div>
            <div className="text-sm text-moon/70">A plain LP holds</div>
            <div className="stat-num text-2xl text-ember">{plain.toFixed(2)} ETH</div>
            <div className="text-sm text-moon/70">about ${perOnePct(plain).toFixed(0)} gained or lost per 1% move</div>
          </div>
        </div>
        <div className="flex items-center gap-4 rounded-md bg-night-2 p-4">
          <Moon lit={plain > 0 ? 1 - HEDGE : 0} label="Artemis liquidity provider: crescent, a third of the price risk lit" />
          <div>
            <div className="text-sm text-moon/70">With Artemis you still carry</div>
            <div className="stat-num text-2xl text-hedge">{guarded.toFixed(2)} ETH</div>
            <div className="text-sm text-moon/70">about ${perOnePct(guarded).toFixed(0)} per 1% move</div>
          </div>
        </div>
      </div>

      <p className="mt-4 max-w-prose text-sm text-moon/75">
        {inRange
          ? "Inside its range the position quietly swaps ETH for USDC as the price rises and back again as it falls. The shaded gap is the price risk Artemis sells off with a short position."
          : price < LOW
            ? "Below its range the position is all ETH, so a plain LP is fully exposed to a falling price. This is where the hedge matters most."
            : "Above its range the position has sold all its ETH, so there is no ETH price risk left to hedge."}{" "}
        This is an illustration: $10,000 in a ±20% range, hedged to 65%. The live position is set per epoch.
      </p>
    </div>
  );
}

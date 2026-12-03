/** A moon disc lit on its right by `lit` (0..1). Used to show how much price risk is still carried. */
export function Moon({ lit, size = 72, label }: { lit: number; size?: number; label: string }) {
  const f = Math.min(1, Math.max(0, lit));
  const r = 50;
  const rx = r * Math.abs(1 - 2 * f);
  const sweep = f < 0.5 ? 0 : 1;
  const litPath =
    f >= 0.995
      ? `M50 0 A50 50 0 1 1 50 100 A50 50 0 1 1 50 0 Z`
      : `M50 0 A${r} ${r} 0 0 1 50 100 A${rx} ${r} 0 0 ${sweep} 50 0 Z`;
  return (
    <svg viewBox="-4 -4 108 108" width={size} height={size} {...(label ? { role: "img", "aria-label": label } : { "aria-hidden": true })}>
      <circle cx="50" cy="50" r="50" fill="#0a1a19" stroke="#e8eee6" strokeOpacity="0.35" />
      {f > 0.004 ? <path d={litPath} fill="#e8eee6" /> : null}
    </svg>
  );
}

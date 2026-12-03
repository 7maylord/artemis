import Link from "next/link";
import type { ReactNode } from "react";
import { Moon } from "./Moon";

export function Panel({ title, children, note }: { title: string; children: ReactNode; note?: string }) {
  return (
    <section className="rounded-md border border-line bg-card p-5">
      <div className="mb-4 flex items-baseline justify-between gap-3 border-b border-line pb-2">
        <h2 className="text-lg font-semibold">{title}</h2>
        {note ? <span className="text-mute-sm">{note}</span> : null}
      </div>
      {children}
    </section>
  );
}

export function Stat({ label, value, unit }: { label: string; value: string; unit?: string }) {
  return (
    <div className="rounded-md border border-line bg-paper p-3">
      <div className="text-sm text-mute">{label}</div>
      <div className="stat-num mt-1 text-lg break-all">
        {value} {unit ? <span className="text-sm font-normal text-mute">{unit}</span> : null}
      </div>
    </div>
  );
}

export function Banner({ kind, children }: { kind: "info" | "warn" | "error" | "ok"; children: ReactNode }) {
  const tone = {
    info: "border-hedge bg-hedge/15",
    warn: "border-ember bg-ember/15",
    error: "border-danger bg-danger/10 text-danger",
    ok: "border-hedge bg-hedge/25",
  }[kind];
  return <div className={`rounded-md border-l-4 px-4 py-2 text-[0.95rem] ${tone}`}>{children}</div>;
}

export function FixtureBadge() {
  return (
    <span className="rounded-full bg-cover/20 px-2 py-0.5 text-xs font-semibold text-cover">
      DEMO FIXTURE — NOT LIVE
    </span>
  );
}

const links = [
  { href: "/", label: "Overview" },
  { href: "/lp", label: "Provide liquidity" },
  { href: "/underwriter", label: "Underwrite" },
  { href: "/activity", label: "Activity" },
  { href: "/demo", label: "Demo" },
];

export function Chrome({ children }: { children: ReactNode }) {
  return (
    <div className="min-h-screen">
      <header className="border-b border-line">
        <div className="mx-auto flex max-w-6xl flex-wrap items-center gap-x-8 gap-y-3 px-5 py-4">
          <Link href="/" className="flex items-center gap-2 text-xl font-bold tracking-tight" style={{ fontFamily: "var(--font-display)" }}>
            <Moon lit={0.35} size={26} label="Artemis crescent" />
            Artemis
          </Link>
          <nav className="flex flex-wrap gap-x-5 gap-y-1 text-[0.95rem]" aria-label="Main">
            {links.map((link) => (
              <Link key={link.href} href={link.href} className="text-mute hover:text-ink hover:underline">
                {link.label}
              </Link>
            ))}
          </nav>
          <span className="ml-auto text-sm text-mute">Unichain Sepolia testnet · mock assets</span>
        </div>
      </header>
      <main className="mx-auto max-w-6xl space-y-6 px-5 py-8">{children}</main>
      <footer className="mx-auto max-w-6xl border-t border-line px-5 py-6 text-sm text-mute">
        Everything shown is read from the contracts. Fork simulations are labelled and are not live evidence. This is a
        testnet demo with mock tokens that have no value.
      </footer>
    </div>
  );
}

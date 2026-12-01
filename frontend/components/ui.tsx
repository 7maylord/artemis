import Link from "next/link";
import type { ReactNode } from "react";

export function Panel({ title, children, note }: { title: string; children: ReactNode; note?: string }) {
  return (
    <section className="rounded-xl border border-zinc-200 bg-white p-5 shadow-sm dark:border-zinc-800 dark:bg-zinc-900">
      <div className="mb-4 flex items-baseline justify-between gap-3">
        <h2 className="text-sm font-semibold tracking-wide uppercase text-zinc-500">{title}</h2>
        {note ? <span className="text-xs text-zinc-400">{note}</span> : null}
      </div>
      {children}
    </section>
  );
}

export function Stat({ label, value, unit }: { label: string; value: string; unit?: string }) {
  return (
    <div className="rounded-lg bg-zinc-50 p-3 dark:bg-zinc-800/60">
      <div className="text-xs text-zinc-500">{label}</div>
      <div className="mt-1 font-mono text-sm break-all">
        {value} {unit ? <span className="text-zinc-400">{unit}</span> : null}
      </div>
    </div>
  );
}

export function Banner({ kind, children }: { kind: "info" | "warn" | "error" | "ok"; children: ReactNode }) {
  const tone = {
    info: "border-sky-300 bg-sky-50 text-sky-900 dark:border-sky-800 dark:bg-sky-950 dark:text-sky-200",
    warn: "border-amber-300 bg-amber-50 text-amber-900 dark:border-amber-800 dark:bg-amber-950 dark:text-amber-200",
    error: "border-red-300 bg-red-50 text-red-900 dark:border-red-800 dark:bg-red-950 dark:text-red-200",
    ok: "border-emerald-300 bg-emerald-50 text-emerald-900 dark:border-emerald-800 dark:bg-emerald-950 dark:text-emerald-200",
  }[kind];
  return <div className={`rounded-lg border px-3 py-2 text-sm ${tone}`}>{children}</div>;
}

export function FixtureBadge() {
  return (
    <span className="rounded-full bg-fuchsia-100 px-2 py-0.5 text-xs font-semibold text-fuchsia-800 dark:bg-fuchsia-900 dark:text-fuchsia-100">
      DEMO FIXTURE — NOT LIVE
    </span>
  );
}

const links = [
  { href: "/", label: "Overview" },
  { href: "/lp", label: "LP" },
  { href: "/underwriter", label: "Underwriter" },
  { href: "/activity", label: "Activity" },
  { href: "/demo", label: "Demo" },
];

export function Chrome({ children }: { children: ReactNode }) {
  return (
    <div className="min-h-screen bg-zinc-50 text-zinc-900 dark:bg-zinc-950 dark:text-zinc-100">
      <header className="border-b border-zinc-200 bg-white/80 backdrop-blur dark:border-zinc-800 dark:bg-zinc-900/80">
        <div className="mx-auto flex max-w-6xl flex-wrap items-center gap-4 px-5 py-4">
          <Link href="/" className="text-lg font-bold tracking-tight">
            Artemis
          </Link>
          <nav className="flex gap-4 text-sm">
            {links.map((link) => (
              <Link key={link.href} href={link.href} className="text-zinc-600 hover:text-zinc-900 dark:text-zinc-400 dark:hover:text-white">
                {link.label}
              </Link>
            ))}
          </nav>
          <span className="ml-auto text-xs text-zinc-400">Unichain Sepolia · 1301</span>
        </div>
      </header>
      <main className="mx-auto max-w-6xl space-y-5 px-5 py-8">{children}</main>
      <footer className="mx-auto max-w-6xl px-5 pb-10 text-xs text-zinc-400">
        Contract views are authoritative. Fork simulations are labelled and are not live evidence.
      </footer>
    </div>
  );
}

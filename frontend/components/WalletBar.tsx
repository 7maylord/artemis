"use client";

import { CHAIN_ID, EXPLORER, shortAddress, txUrl } from "@/lib/config";
import { walletAvailable } from "@/lib/hooks";
import { useWalletContext } from "./wallet-context";
import { Banner } from "./ui";

export function WalletBar() {
  const { account, chainId, error, pending, connect, switchChain, setError } = useWalletContext();
  const wrongChain = Boolean(account) && chainId !== CHAIN_ID;
  const privyEnabled = Boolean(process.env.NEXT_PUBLIC_PRIVY_APP_ID);

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center gap-3 rounded-xl border border-zinc-200 bg-white p-4 dark:border-zinc-800 dark:bg-zinc-900">
        {!privyEnabled && !walletAvailable() ? (
          <Banner kind="warn">No injected wallet detected. Reads still work; transactions need a browser wallet.</Banner>
        ) : null}
        <button
          type="button"
          onClick={() => void connect()}
          className="rounded-lg bg-zinc-900 px-4 py-2 text-sm font-medium text-white dark:bg-white dark:text-zinc-900"
        >
          {account ? shortAddress(account) : privyEnabled ? "Sign in with Privy" : "Connect wallet"}
        </button>
        {wrongChain ? (
          <button
            type="button"
            onClick={() => void switchChain()}
            className="rounded-lg border border-amber-400 px-4 py-2 text-sm font-medium text-amber-800 dark:text-amber-200"
          >
            Switch to Unichain Sepolia
          </button>
        ) : null}
        {account && !wrongChain ? <span className="text-xs text-emerald-600">Correct network</span> : null}
      </div>

      {error ? (
        <Banner kind="error">
          <span>{error}</span>{" "}
          <button type="button" className="underline" onClick={() => setError(null)}>
            dismiss
          </button>
        </Banner>
      ) : null}

      {pending.length > 0 ? (
        <div className="rounded-lg border border-sky-200 bg-sky-50 p-3 text-sm dark:border-sky-800 dark:bg-sky-950">
          <div className="font-medium">Pending / recent transactions</div>
          <ul className="mt-2 space-y-1">
            {pending.map((tx) => (
              <li key={tx.hash} className="flex flex-wrap items-center gap-2 font-mono text-xs">
                <span className="font-sans">{tx.label}</span>
                <a className="underline" href={txUrl(tx.hash)} target="_blank" rel="noreferrer">
                  {shortAddress(tx.hash)}
                </a>
              </li>
            ))}
          </ul>
          <div className="mt-2 text-xs text-zinc-500">
            Hashes survive reload. Check status on{" "}
            <a className="underline" href={EXPLORER} target="_blank" rel="noreferrer">
              the explorer
            </a>
            .
          </div>
        </div>
      ) : null}
    </div>
  );
}

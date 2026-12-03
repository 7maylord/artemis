"use client";

import { CHAIN_ID, EXPLORER, shortAddress, txUrl } from "@/lib/config";
import { useWalletContext } from "./wallet-context";
import { Banner } from "./ui";

export function WalletBar() {
  const { account, chainId, error, pending, available, connect, switchChain, setError } = useWalletContext();
  const wrongChain = Boolean(account) && chainId !== CHAIN_ID;
  const privyEnabled = Boolean(process.env.NEXT_PUBLIC_PRIVY_APP_ID);

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center justify-end gap-3">
        {!privyEnabled && !available ? (
          <Banner kind="warn">No injected wallet detected. Reads still work; transactions need a browser wallet.</Banner>
        ) : null}
        <button
          type="button"
          onClick={() => void connect()}
          className="btn btn-primary"
        >
          {account ? shortAddress(account) : privyEnabled ? "Sign in with Privy" : "Connect wallet"}
        </button>
        {wrongChain ? (
          <button
            type="button"
            onClick={() => void switchChain()}
            className="btn btn-warn"
          >
            Switch to Unichain Sepolia
          </button>
        ) : null}
        {account && !wrongChain ? <span className="text-xs text-hedge">Correct network</span> : null}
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
        <div className="rounded-md border-l-4 border-hedge bg-hedge/15 p-3 text-[0.95rem]">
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
          <div className="mt-2 text-sm text-mute">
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

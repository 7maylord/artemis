"use client";

import { useCallback, useState } from "react";
import type { ReactNode } from "react";
import { PrivyProvider, usePrivy, useSendTransaction, useWallets } from "@privy-io/react-auth";
import type { Address, Hash } from "viem";
import { chain, getPublicClient } from "@/lib/client";
import { CHAIN_ID } from "@/lib/config";
import { readPending, type PendingTx } from "@/lib/hooks";
import { WalletContext } from "./wallet-context";

function writePending(items: PendingTx[]) {
  if (typeof window === "undefined") return;
  window.localStorage.setItem("artemis.pending-txs", JSON.stringify(items.slice(-20)));
}

function PrivyInner({ children }: { children: ReactNode }) {
  const { ready, authenticated, login } = usePrivy();
  const { wallets } = useWallets();
  const { sendTransaction } = useSendTransaction();
  const wallet = wallets.find((w) => w.address) ?? wallets[0];
  const account = (wallet?.address as Address | undefined) ?? null;
  const rawChainId = wallet?.chainId;
  const chainId = rawChainId ? Number(String(rawChainId).split(":").pop()) : null;
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState<PendingTx[]>(() => readPending());

  const connect = useCallback(async () => {
    if (!ready) return;
    if (!authenticated) {
      try {
        setError(null);
        await login();
      } catch {
        setError("Privy login was cancelled or failed.");
      }
    } else if (!wallet) {
      setError("No wallet is connected to Privy yet.");
    }
  }, [ready, authenticated, login, wallet]);

  const switchChain = useCallback(async () => {
    if (!wallet) return;
    try {
      setError(null);
      await wallet.switchChain(CHAIN_ID);
    } catch {
      setError("Could not switch Privy wallet to Unichain Sepolia.");
    }
  }, [wallet]);

  const send = useCallback(
    async (to: Address, data: `0x${string}`, label: string): Promise<Hash | null> => {
      if (!wallet || !account) {
        setError("Connect a Privy wallet first.");
        return null;
      }
      if (chainId !== CHAIN_ID) {
        setError("Wrong network. Switch to Unichain Sepolia first.");
        return null;
      }
      try {
        setError(null);
        const result = await sendTransaction(
          { to, data, value: 0n, chainId: CHAIN_ID } as never,
          { address: wallet.address },
        );
        const hash = result.hash as Hash;
        const next = [...readPending(), { hash, label, at: Date.now() }];
        writePending(next);
        setPending(next);
        void (async () => {
          try {
            const receipt = await getPublicClient().waitForTransactionReceipt({ hash });
            const remaining = readPending().filter((tx) => tx.hash !== hash);
            writePending(remaining);
            setPending(remaining);
            if (receipt.status !== "success") setError(`${label} reverted: ${hash}`);
          } catch {
            // Keep the hash visible for explorer lookup.
          }
        })();
        return hash;
      } catch (e) {
        setError(e instanceof Error && /reject|deny|cancel/i.test(e.message)
          ? `${label} rejected in wallet.`
          : `${label} failed to submit.`);
        return null;
      }
    },
    [wallet, account, chainId, sendTransaction]
  );

  return (
    <WalletContext.Provider value={{ account, chainId, error, setError, pending, available: true, connect, switchChain, send }}>
      {children}
    </WalletContext.Provider>
  );
}

export function PrivyWalletProvider({ children }: { children: ReactNode }) {
  const appId = process.env.NEXT_PUBLIC_PRIVY_APP_ID;
  const clientId = process.env.NEXT_PUBLIC_PRIVY_CLIENT_ID;
  return (
    <PrivyProvider
      appId={appId ?? ""}
      clientId={clientId}
      config={{
        embeddedWallets: { ethereum: { createOnLogin: "users-without-wallets" } },
        loginMethods: ["email", "wallet"],
        defaultChain: chain,
        supportedChains: [chain],
      }}
    >
      <PrivyInner>{children}</PrivyInner>
    </PrivyProvider>
  );
}

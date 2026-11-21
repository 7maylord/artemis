"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import type { Address, Hash } from "viem";
import { getPublicClient } from "./client";
import { CHAIN_ID } from "./config";

export type PollResult<T> = {
  data: T | null;
  error: string | null;
  loading: boolean;
  updatedAt: number | null;
  refresh: () => void;
};

/**
 * Reconnect-safe polling. A failed read keeps the last good value and surfaces
 * the error; returning to the tab triggers an immediate refresh.
 */
export function usePolling<T>(loader: () => Promise<T>, intervalMs = 6_000, enabled = true): PollResult<T> {
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [updatedAt, setUpdatedAt] = useState<number | null>(null);
  const [tick, setTick] = useState(0);
  const loaderRef = useRef(loader);
  useEffect(() => {
    loaderRef.current = loader;
  }, [loader]);

  useEffect(() => {
    if (!enabled) return;
    let cancelled = false;
    const run = async () => {
      try {
        const next = await loaderRef.current();
        if (!cancelled) {
          setData(next);
          setError(null);
          setUpdatedAt(Date.now());
        }
      } catch (e) {
        if (!cancelled) setError(e instanceof Error ? e.message : "Unable to read chain state");
      } finally {
        if (!cancelled) setLoading(false);
      }
    };
    void run();
    const id = window.setInterval(run, intervalMs);
    const onVisible = () => {
      if (document.visibilityState === "visible") void run();
    };
    document.addEventListener("visibilitychange", onVisible);
    window.addEventListener("online", onVisible);
    return () => {
      cancelled = true;
      window.clearInterval(id);
      document.removeEventListener("visibilitychange", onVisible);
      window.removeEventListener("online", onVisible);
    };
  }, [intervalMs, enabled, tick]);

  const refresh = useCallback(() => setTick((t) => t + 1), []);
  return { data, error, loading: enabled && loading, updatedAt, refresh };
}

type EthereumProvider = {
  request: (args: { method: string; params?: unknown[] }) => Promise<unknown>;
  on?: (event: string, handler: (...args: unknown[]) => void) => void;
  removeListener?: (event: string, handler: (...args: unknown[]) => void) => void;
};

function provider(): EthereumProvider | null {
  if (typeof window === "undefined") return null;
  const eth = (window as unknown as { ethereum?: EthereumProvider }).ethereum;
  return eth ?? null;
}

export function walletAvailable(): boolean {
  return provider() !== null;
}

const PENDING_KEY = "artemis.pending-txs";

export type PendingTx = { hash: Hash; label: string; at: number };

export function readPending(): PendingTx[] {
  if (typeof window === "undefined") return [];
  try {
    return JSON.parse(window.localStorage.getItem(PENDING_KEY) ?? "[]") as PendingTx[];
  } catch {
    return [];
  }
}

function writePending(items: PendingTx[]) {
  if (typeof window === "undefined") return;
  window.localStorage.setItem(PENDING_KEY, JSON.stringify(items.slice(-20)));
}

export function useWallet() {
  const [account, setAccount] = useState<Address | null>(null);
  const [chainId, setChainId] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState<PendingTx[]>([]);
  const [available, setAvailable] = useState(false);

  const sync = useCallback(async () => {
    const p = provider();
    if (!p) return;
    try {
      const accounts = (await p.request({ method: "eth_accounts" })) as Address[];
      const id = (await p.request({ method: "eth_chainId" })) as string;
      setAccount(accounts[0] ?? null);
      setChainId(Number.parseInt(id, 16));
    } catch {
      setAccount(null);
    }
  }, []);

  useEffect(() => {
    const id = window.setTimeout(() => void sync(), 0);
    const p = provider();
    const handler = () => void sync();
    p?.on?.("accountsChanged", handler);
    p?.on?.("chainChanged", handler);
    return () => {
      window.clearTimeout(id);
      p?.removeListener?.("accountsChanged", handler);
      p?.removeListener?.("chainChanged", handler);
    };
  }, [sync]);

  // Recover pending transactions after a browser reload. Deferred so the
  // server-rendered HTML and first client render agree (no hydration mismatch).
  useEffect(() => {
    const id = window.setTimeout(() => {
      setPending(readPending());
      setAvailable(walletAvailable());
    }, 0);
    return () => window.clearTimeout(id);
  }, []);

  useEffect(() => {
    const saved = readPending();
    if (saved.length === 0) return;
    let cancelled = false;
    void (async () => {
      const client = getPublicClient();
      const stillPending: PendingTx[] = [];
      for (const tx of saved) {
        try {
          const receipt = await client.getTransactionReceipt({ hash: tx.hash });
          if (receipt.status !== "success") setError(`Transaction ${tx.label} reverted: ${tx.hash}`);
        } catch {
          if (!cancelled) stillPending.push(tx);
        }
      }
      if (!cancelled) {
        writePending(stillPending);
        setPending(stillPending);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  const connect = useCallback(async () => {
    const p = provider();
    if (!p) {
      setError("No injected wallet found. Install a browser wallet to continue.");
      return;
    }
    try {
      setError(null);
      const accounts = (await p.request({ method: "eth_requestAccounts" })) as Address[];
      const id = (await p.request({ method: "eth_chainId" })) as string;
      setAccount(accounts[0] ?? null);
      setChainId(Number.parseInt(id, 16));
    } catch (e) {
      setError(e && typeof e === "object" && "code" in e && (e as { code: number }).code === 4001
        ? "Wallet connection rejected."
        : "Wallet connection failed.");
    }
  }, []);

  const switchChain = useCallback(async () => {
    const p = provider();
    if (!p) return;
    try {
      await p.request({
        method: "wallet_switchEthereumChain",
        params: [{ chainId: `0x${CHAIN_ID.toString(16)}` }],
      });
      await sync();
    } catch (e) {
      setError(e && typeof e === "object" && "code" in e && (e as { code: number }).code === 4001
        ? "Chain switch rejected."
        : "Could not switch to Unichain Sepolia.");
    }
  }, [sync]);

  const send = useCallback(
    async (to: Address, data: `0x${string}`, label: string): Promise<Hash | null> => {
      const p = provider();
      if (!p || !account) {
        setError("Connect a wallet first.");
        return null;
      }
      if (chainId !== CHAIN_ID) {
        setError("Wrong network. Switch to Unichain Sepolia first.");
        return null;
      }
      try {
        setError(null);
        const hash = (await p.request({
          method: "eth_sendTransaction",
          params: [{ from: account, to, data }],
        })) as Hash;
        const next = [...readPending(), { hash, label, at: Date.now() }];
        writePending(next);
        setPending(next);
        // Reconcile in the background so a reload during pending work is safe.
        void (async () => {
          try {
            const receipt = await getPublicClient().waitForTransactionReceipt({ hash });
            const remaining = readPending().filter((item) => item.hash !== hash);
            writePending(remaining);
            setPending(remaining);
            if (receipt.status !== "success") setError(`${label} reverted: ${hash}`);
          } catch {
            // Keep the hash visible; the user can follow it in the explorer.
          }
        })();
        return hash;
      } catch (e) {
        setError(e && typeof e === "object" && "code" in e && (e as { code: number }).code === 4001
          ? `${label} rejected in wallet.`
          : `${label} failed to submit.`);
        return null;
      }
    },
    [account, chainId]
  );

  return { account, chainId, error, setError, pending, available, connect, switchChain, send };
}

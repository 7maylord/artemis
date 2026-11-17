"use client";

import { createContext, useContext } from "react";
import type { ReactNode } from "react";
import { useWallet } from "@/lib/hooks";

type WalletValue = ReturnType<typeof useWallet>;

const WalletContext = createContext<WalletValue | null>(null);

export function WalletProvider({ children }: { children: ReactNode }) {
  const wallet = useWallet();
  return <WalletContext.Provider value={wallet}>{children}</WalletContext.Provider>;
}

export function useWalletContext(): WalletValue {
  const value = useContext(WalletContext);
  if (!value) throw new Error("useWalletContext must be used inside WalletProvider");
  return value;
}

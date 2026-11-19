"use client";

import { createContext, useContext } from "react";
import type { useWallet } from "@/lib/hooks";

export type WalletValue = ReturnType<typeof useWallet>;

export const WalletContext = createContext<WalletValue | null>(null);

export function useWalletContext(): WalletValue {
  const value = useContext(WalletContext);
  if (!value) throw new Error("useWalletContext must be used inside WalletProvider");
  return value;
}

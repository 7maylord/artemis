"use client";

import type { ReactNode } from "react";
import { useWallet } from "@/lib/hooks";
import { WalletContext } from "./wallet-context";

export function InjectedWalletProvider({ children }: { children: ReactNode }) {
  const wallet = useWallet();
  return <WalletContext.Provider value={wallet}>{children}</WalletContext.Provider>;
}

"use client";

import type { ReactNode } from "react";
import { InjectedWalletProvider } from "./InjectedWallet";
import { PrivyWalletProvider } from "./PrivyWallet";

export { useWalletContext } from "./wallet-context";

/** Privy is used when configured; otherwise the injected wallet is a local fallback. */
export function WalletProvider({ children }: { children: ReactNode }) {
  if (process.env.NEXT_PUBLIC_PRIVY_APP_ID) {
    return <PrivyWalletProvider>{children}</PrivyWalletProvider>;
  }
  return <InjectedWalletProvider>{children}</InjectedWalletProvider>;
}

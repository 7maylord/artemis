import type { Metadata } from "next";
import type { ReactNode } from "react";
import { Chrome, Banner } from "@/components/ui";
import { WalletBar } from "@/components/WalletBar";
import { WalletProvider } from "@/components/WalletProvider";
import { fixturesEnabled, isConfigured, RPC_URLS } from "@/lib/config";
import "./globals.css";

export const metadata: Metadata = {
  title: "Artemis — managed LP with capped coverage",
  description: "Unichain Sepolia dashboard for the Artemis managed strategy.",
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body className="font-sans antialiased">
        <WalletProvider>
          <Chrome>
            <WalletBar />
            {!isConfigured() ? (
              <Banner kind="error">
                Contracts are not configured. Set <code>NEXT_PUBLIC_USDC_ADDRESS</code>,{" "}
                <code>NEXT_PUBLIC_LP_VAULT_ADDRESS</code> and{" "}
                <code>NEXT_PUBLIC_UNDERWRITER_ADDRESS</code> in <code>frontend/.env.local</code>. No chain state can be
                shown until then.
              </Banner>
            ) : null}
            {fixturesEnabled ? (
              <Banner kind="warn">Demo fixtures are enabled. Values marked “DEMO FIXTURE — NOT LIVE” are not chain state.</Banner>
            ) : null}
            <div className="text-xs text-zinc-400">
              RPC: <span className="font-mono">{RPC_URLS[0]}</span>
              {RPC_URLS.length > 1 ? ` (fallback: ${RPC_URLS.length - 1})` : null}
            </div>
            {children}
          </Chrome>
        </WalletProvider>
      </body>
    </html>
  );
}

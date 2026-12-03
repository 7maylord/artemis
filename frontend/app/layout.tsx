import type { Metadata } from "next";
import { Bricolage_Grotesque, Newsreader } from "next/font/google";
import type { ReactNode } from "react";
import { Chrome, Banner } from "@/components/ui";
import { WalletBar } from "@/components/WalletBar";
import { WalletProvider } from "@/components/WalletProvider";
import { fixturesEnabled, isConfigured, RPC_URLS } from "@/lib/config";
import "./globals.css";

const display = Bricolage_Grotesque({ subsets: ["latin"], variable: "--font-bricolage", display: "swap" });
const body = Newsreader({ subsets: ["latin"], variable: "--font-newsreader", display: "swap" });

export const metadata: Metadata = {
  title: "Artemis — liquidity provision with the price risk hedged",
  description:
    "Artemis is a managed Uniswap v4 liquidity strategy on Unichain Sepolia that automatically hedges most of the ETH price risk and backs the rest with a capped reserve.",
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en" className={`${display.variable} ${body.variable}`}>
      <body className="antialiased">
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
            {children}
            <div className="text-sm text-mute">
              Reading from <span className="font-mono">{RPC_URLS[0]}</span>
              {RPC_URLS.length > 1 ? ` (${RPC_URLS.length - 1} fallback)` : null}
            </div>
          </Chrome>
        </WalletProvider>
      </body>
    </html>
  );
}

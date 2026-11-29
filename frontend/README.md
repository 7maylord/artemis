# Artemis frontend

Static Next.js 16 dashboard for the managed LP + capped-coverage strategy on
Unichain Sepolia. No server routes, database, signing service, or privileged key.

Pages:
- `/` — overview: epoch state, hedge exposure, coverage reserve, contract addresses.
- `/lp` — enrollment, cancellation, target/confirmed exposure, settlement and redemption.
- `/underwriter` — deposit/redeem, reserved vs free capital, premiums, claims, frozen-state explanations.
- `/activity` — deployment-block-bounded, chunked log reads with explorer links and explicit partial-read errors.

## Setup

```bash
pnpm install
cp .env.example .env.local
# fill in deployed contract addresses and an optional RPC override
pnpm dev
```

Environment variables (all browser-safe; never put a wallet private key here):

| Variable | Purpose |
| --- | --- |
| `NEXT_PUBLIC_RPC_URL` | Optional primary RPC; falls back to `https://sepolia.unichain.org` |
| `NEXT_PUBLIC_USDC_ADDRESS` | USDC token used by the strategy |
| `NEXT_PUBLIC_LP_VAULT_ADDRESS` | `ArtemisVault` |
| `NEXT_PUBLIC_UNDERWRITER_ADDRESS` | `UnderwriterVault` |
| `NEXT_PUBLIC_SETTLEMENT_ADDRESS` | `EpochSettlement` (display only) |
| `NEXT_PUBLIC_ADAPTER_ADDRESS` | `UniPerpHedgeAdapter` |
| `NEXT_PUBLIC_HOOK_ADDRESS` | `ArtemisHook` (display only) |
| `NEXT_PUBLIC_DEPLOYMENT_BLOCK` | Lower bound for activity log reads |
| `NEXT_PUBLIC_DEMO_FIXTURES` | `1` enables a visible demo-fixture banner. Off by default. |

With no addresses configured the UI explicitly reports that it cannot establish
current state; it does not substitute placeholder data.

## Behaviour

- Contract views are authoritative. Reads are polled every 6s (10s for activity),
  survive tab backgrounding, refresh on reconnect, and keep the last good value
  with a visible error when RPC fails.
- Wallet actions use Privy when `NEXT_PUBLIC_PRIVY_APP_ID` is set (email/wallet
  login with an embedded wallet on Unichain Sepolia), and fall back to an
  injected EIP-1193 provider when it is not. Wrong chain, rejection and
  replacement are surfaced in both modes. Transaction hashes persist across reload and are
  reconciled with receipts in the background.
- Oracle payloads are never fetched or signed by this UI for unattended work.
  Automation is external (Reactive + venue services).

The deployed design uses Chainlink's on-chain ETH/USD feed for the venue and
Artemis execution-price freshness. It needs no API key, relayer, or price-update
transaction.

See `../docs/fork-demo.md` for live-testnet vs fork demo modes.

## Checks

```bash
pnpm typecheck
pnpm lint
pnpm build
```

`pnpm build` produces a static site in `out/`.

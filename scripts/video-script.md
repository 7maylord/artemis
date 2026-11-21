# Demo video script (~2:45)

Purpose: show that Artemis runs unattended cross-chain automation without an
Artemis backend, and that Reactive Omni is what makes that possible. Every
claim on screen must be backed by a transaction hash or a contract read.

## 0:00–0:15 — The problem

**Narration**
"Hedging a Uniswap v4 position normally needs a keeper: a server watching swaps,
signing trades, and staying online. Artemis has no server. The automation lives
on Reactive Network, and the hedge happens on Unichain Sepolia."

**On screen**
Title card: `Artemis — managed LP, automatic hedge, capped coverage`.
Small subtitle: `Unichain Sepolia · Reactive Lasna · no Artemis backend`.

## 0:15–0:40 — What Artemis is

**Narration**
"LPs deposit USDC in batches. Underwriters fund a separate reserve. One epoch at
a time, Artemis runs a concentrated ETH/USDC position, keeps most of the ETH
exposure, and hedges only the configured share. If the strategy underperforms
its holding benchmark at close, the reserve covers the shortfall up to a cap."

**On screen**
Open `/lp` and `/underwriter`. Point at enrollment, reserve, and policy maximum.
Overlay defaults: `hedge 65% · coverage 35% · cap 5% · premium 25 bp`.

## 0:40–1:10 — Why Omni changes the design

**Narration**
"Here's where Reactive Omni matters. A hook swap emits a bounded signal — with
an epoch-snapshotted critical-drift threshold that can bypass the cooldown for a
sharp inventory shift. The hook never calls the venue, so a venue failure cannot
break a swap. The signal
is an event. ArtemisReactive on Lasna subscribes to it, checks origin chain,
contract, event shape, epoch identity, freshness and duplicates, then requests
a callback on Unichain. The callback contract accepts calls only from the
official callback proxy and only from that one reactive contract."

**On screen**
Show the three checks side by side:
`event → onlySystem react → requestCallbackV_1_0`
`callback → onlyServiceProvider + onlyCallbackSender`
Dealers: no private key in browser, no polling daemon, no Artemis server.

## 1:10–1:40 — The live chain

**Narration**
"One real swap triggered this whole chain. The hook emitted a target of minus
zero point zero six five six ETH; Lasna reacted and requested a callback; the
destination callback opened a short; the adapter then read the venue back and
recorded confirmed exposure matching it exactly."

**On screen**
Explorer, one hash at a time:
- origin swap `0xa4e4faa1…988e8ac97`
- Lasna react `0x0f428dea…36e209`
- destination callback `0x65d96782…75f8fe715`
Then contract read: `confirmedExposureWad = -65648050000000000` and
`aggregateVenueExposureWad` with the same value.

**Overlay**
"Confirmations come from venue state, never from the submitted order."

## 1:40–2:05 — Unattended, not just remote-controlled

**Narration**
"Omni also removes the need for a browser to stay open. Cron100 wakes the same
reactive contract, which asks the destination to reconcile venue state. That is
the recovery path when an order is partial or a confirmation is missed. Callback
gas and funding are explicit: two point five million gas measured against a
roughly one million-gas call path, five lREACT on Lasna and zero point zero one
ETH on the destination."

**On screen**
Show one scheduled-check callback in the activity view. Show the proxy callback
config with `gasLimit: 2500000`.

## 2:05–2:30 — Coverage and settlement

**Narration**
"At close, signals halt, the hedge flattens, and settlement takes one price
observation. The payout is the smaller of the covered shortfall, the five
percent cap, and the remaining reservation. Unused reserve is released only at
finalization, and both LPs and underwriters pull their redemption."

**On screen**
Underwriter page: reserved vs free capital, earned premiums, frozen controls.
Then the formula overlay:
`payout = min(shortfall × coverage, entry × cap, reserved)`.

## 2:30–2:45 — Honest close

**Narration**
"This is a live testnet flow against a self-deployed venue using mock, openly
mintable assets — not mainnet and not the canonical deployment. One recorded
attempt is evidence of a working path, not a performance SLA. The contracts,
ABIs, addresses and hashes are in the repository for anyone to reproduce."

**On screen**
Repo root: `README.md`, `deployments/evidence.md`, `deployments/abis/`.
End card: `Contracts authoritative · no backend · no privileged browser key`.

## Production notes

- Keep total narration near 400 words; the timings above assume ~145 wpm.
- Prefer contract reads and explorer receipts over slides where possible.
- Show the wrong-chain and rejection states briefly if time allows — they make
  the "no backend" claim more credible.
- Do not describe the self-deployed venue as the canonical venue, and do not
  derive any latency or success-rate claim from this single attempt.

# Demo voiceover (2:30)

Video: `artemis-demo.mp4`, 1280x720, 150 s, screen only, no audio. Read at a calm
pace (about 2.3 words per second). Each block starts at the timestamp shown; if a
block runs long, trim the last sentence rather than speeding up.

**0:00 Home (10 s)**
Artemis is a managed Uniswap v4 liquidity strategy. It earns fees for liquidity
providers while automatically hedging most of the ETH price risk. Everything you
will see is live on Unichain Sepolia.

**0:10 The Moon Dial (15 s)**
Here is the idea. Drag the price. A normal liquidity provider, in amber, keeps
selling ETH as the price falls, so they end up holding the wrong amount at the
wrong time. Artemis opens an offsetting short, in green, sized to sixty-five
percent of that exposure. The full moon is the risk you carry alone; the crescent
is what is left with Artemis. This chart is an illustration.

**0:25 Problem, hedge, backstop (10 s)**
Three parts: the problem, the hedge, and the backstop. Underwriters lock a reserve
that covers thirty-five percent of any shortfall, capped at five percent of
capital, and they earn a premium for it.

**0:35 The epoch track (10 s)**
Everything runs in epochs: enroll, activate, hedge, close, collect. This tracker
reads the contract live. Epoch three is in the hedge stage right now.

**0:45 Who does what (7 s)**
Liquidity providers deposit USDC. Underwriters fund the reserve. The automation
does the hedging, with no server of ours.

**0:52 What happens after a swap (14 s)**
After a swap in the pool, the hook sets a new hedge target. Reactive Network
notices, calls back on Unichain, and the adapter resizes the short. In this panel,
the hedge the strategy wants and the hedge the venue confirms are both minus
zero point zero eight five seven ETH.

**1:06 LP desk (9 s)**
The LP desk is where providers deposit during enrollment and withdraw their share
once the epoch settles.

**1:15 Underwriter desk (10 s)**
The underwriter desk shows reserved against free capital and the premium earned.
While a policy is active, the reserve is frozen.

**1:25 Activity (13 s)**
The activity page reads events straight from the contracts. This is the loop we
just ran: target and confirmed exposure match. Zero seconds from the swap to
Reactive, three seconds to the callback, eighteen to confirmation, twenty-one
seconds end to end.

**1:38 Demo page (10 s)**
The demo page mints test tokens and makes swaps. That is how we triggered this
loop. The assets are mock and openly mintable.

**1:48 Proof: origin swap (11 s)**
Now the proof. This is the swap on Unichain, block sixty-nine million, four
hundred sixty-seven thousand, nine hundred forty. The hook emitted the hedge
signal inside this transaction.

**1:59 Proof: Reactive (10 s)**
In the same second, on the Reactive network, the Lasna contract reacts and
requests a callback.

**2:09 Proof: callback (10 s)**
Three seconds later the callback lands on Unichain and dispatches the hedge. The
adapter requests the new exposure.

**2:19 Proof: confirmation (7 s)**
The venue confirms minus zero point zero eight five seven ETH, read back from
venue state, not from the order.

**2:26 Close (4 s)**
Artemis: managed liquidity, automatic hedge, capped coverage. Testnet, mock
assets.

## Hashes shown (also in the README Submission table)

| Step | Tx |
| --- | --- |
| Origin swap, Unichain 69467940 | `0xb2926701b700b283fe2ed2d46a73ec389cb3e2f0c50500a7b850ffb9742dcef6` |
| Reactive `HedgeRelayed`, Lasna 9871886 | `0xce078c3a7604bbcf3749dd6bce52301d012da66b0707c529ac72d1dbf1f49307` |
| Callback, Unichain 69467943 | `0x8cb7c5b99be59ab4e210b8deebc49b2620889a3f42157c81827e32df29e435f9` |
| Venue confirms, Unichain 69467959 | `0xa8c57e02cf3fefd2005b9a8ff7005d3d35f7b430b8a66b01ac0bda09336babb3` |

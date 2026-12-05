# Mystery Name Draw Roadmap

Private planning, architecture, roadmap, and product management repository for the Mystery Name Draw project.

Last reviewed 26 November 2026, the morning of the first real exchange.

---

# Product Vision

Create a privacy-first platform that enables anonymous exchanges while preventing organizers from viewing assignments.

The platform should support:

- Gift exchanges
- Book exchanges
- Board game swaps
- Office celebrations
- Community events
- Hobby-group exchanges

---

# Core Differentiator

Organizers manage events.

Participants receive assignments.

Organizers never see assignment relationships.

This is the primary product value proposition, and it's enforced rather than promised: `organizer_view` returns no assignments at all, drawn or not, and the functions that can see a pairing are granted only to the service role. No browser can reach them.

## The second differentiator

Nobody signs up for anything.

No accounts, no passwords, no app to install. Each person's identity is a secret link, which means a grandmother in another country can take part by tapping an email. This is what makes the first one affordable: there's no account for an organizer to log into and nothing for them to be tempted by.

## The third

Anonymous two-way messaging.

A giver can write to the person they drew. A receiver can write back to whoever drew them, and never finds out who that is. Two conversations, neither of which leaks the draw.

---

# Technology Decisions

Settled, not TBD.

## Frontend

- React with TypeScript
- Vite
- Static site on GitHub Pages, no server of its own
- Hash routing, hand-rolled, because GitHub Pages has no SPA fallback

Not Next.js: there's no server-side rendering requirement, and a static bundle costs nothing to host.

## Backend

- Supabase: Postgres, row-level security, Edge Functions (Deno), pg_cron, Vault
- All writes go through `security definer` functions. Row-level security is on with no policies, so nothing is reachable except through a function that was deliberately granted.

## Email

- Resend, sending as `hello@mysterynamedraw.com`
- Queued to an outbox table, drained hourly by a scheduled Edge Function
- Retries with attempt counts and error capture; five attempts before a row is given up on

## Notifications

### MVP
- Email

### Future
- SMS
- Push notifications

---

# Milestones

## Milestone 1 – Foundation — DONE

- [x] Register domain
- [x] Finalize branding
- [x] Create repositories
- [x] Select technology stack
- [x] Database schema
- ~~Architecture diagrams~~ — dropped. The migrations and the typed client are the architecture; a diagram would be documentation of documentation.

---

## Milestone 2 – MVP — DONE

- [x] Event creation
- [x] Registration links
- [x] Participant registration
- [x] Wishlist collection
- [x] Draw algorithm
- [x] Email notifications
- [x] Organizer dashboard

Success Criteria:

A real-world event can be completed end-to-end using email notifications.

Status: in progress. The first real exchange has 13 people across the United States and Brazil. Registration closes Friday 27 November; the draw runs Saturday 28 November. This criterion is answered on Saturday and not before.

---

## Milestone 3 – Beta — MOSTLY DONE

- [x] Participant editing
- [x] Event editing
- [x] Registration management — close early, reopen, regenerate the event code
- [x] Exclusion support — in both directions, and from both sides
- [ ] User testing
- [ ] Bug fixes

Success Criteria:

Multiple groups successfully run exchanges.

Notes:

Exclusions are richer than the original line suggests. An organizer can set them on somebody's behalf, and a participant can set their own; the organizer sees both but can only undo their own, because the other is that person's private choice. Each one works in a single direction, so refusing to give to somebody doesn't stop them giving to you.

---

## Milestone 4 – Monetization

- [ ] Pricing strategy
- [ ] Payment integration
- [ ] Premium features
- [ ] Usage limits

Success Criteria:

First paid event processed.

Constraint, recorded rather than discovered later:

Resend Pro is $20/month and is running now. The standing rule is no recurring costs for an app that isn't earning, so this milestone has a clock on it that started in November 2026. The free tier is the obvious lever — see Quick Draw below, which needs no email at all.

---

## Milestone 5 – Premium Features

- [ ] SMS notifications
- [ ] Reminder campaigns
- [ ] Advanced event templates
- [ ] AI gift suggestions — see the question below
- [ ] AI wishlist summaries — see the question below

Open question, to be decided deliberately:

Both AI features mean sending participants' wishlists to a model. That may be fine, but it cuts against the privacy-first positioning at the top of this document, and the decision shouldn't be inherited from a bullet list. Before building either, write down where that data goes, whether it leaves the account, and what a participant is told.

---

## Milestone 6 – Launch

- [ ] Landing page
- [ ] Privacy policy
- [ ] Terms of service
- [ ] Production deployment
- [ ] ~~App Store submission~~ — questioned

The landing page, privacy policy, and production deployment already exist. App Store submission is worth justifying before doing: the whole point is that nobody installs anything or creates an account, and a participant arrives by tapping a link in an email. A listing may be a shell with nothing behind it, unlike the other Brain Bench apps where installation is the product.

---

# Features Built But Not Previously On This Roadmap

## Anonymous messaging

Two threads per assignment. The giver sees the name of the person they drew; the receiver only ever sees "Your Giver." Organizers can switch it off for a whole exchange, but not per person — a per-person mute would let the one person who can see every pairing act on something only they know.

## Quick Draw

A standalone, on-the-spot draw. Paste a list of names, pick what the draw is for, get the result on screen. No email, no exchange, no accounts, nothing stored.

This is the strongest candidate for a permanent free tier, since it costs nothing to run.

## Shared email addresses

Several people can share one inbox — a mother and two daughters giving separately and all reading the same address. Each gets their own row, their own link, and their own email. The shared registration link uses the name typed to tell them apart, and refuses rather than guesses when it can't.

## Opting out of reminders

A participant can turn reminders off and still receive the one email that matters — their draw result — plus any private messages. Said plainly in the opt-out confirmation.

---

# Database Schema

Ten tables, not three. The shape that matters:

## exchanges

The event. Name, dates, budget and currency, a free-text second budget line for mixed-currency exchanges, time zone, organizer name and address, whether the organizer takes part, reminder settings, whether anyone with the link may join, whether messaging is on, when registration was closed early, when the draw ran, and a hash of the organizer's management token.

## invitees

A person in one exchange. Name, email, status (Invite Pending, Invited, Registered), wishlist, preferences, whether they're the organizer, whether they joined themselves, when they opted out of reminders, and a hash of their personal token.

Several rows may share an email address.

## assignments

Who gives to whom. Reachable only by the service role. Never returned to any browser, including the organizer's.

## restrictions

Who must not be matched with whom, in a single direction, with a flag for whether the organizer set it or the person did.

## messages

The two anonymous threads per assignment.

## notifications

The outbox. Every email is a row here first: kind, recipient, context, when it may be sent, when it was claimed, when it was sent, how many attempts, and the last error. This is what makes retries, rate-limit recovery, and after-the-fact diagnosis possible.

## invitee_tokens and exchange_tokens

Links that were mailed out, hashed, with an expiry. Separate from the person's primary token so that an emailed link can be retired — when an address is corrected, for instance — without locking somebody out of a link they're already using.

## Notes

- There is no phone column. SMS is a future idea; carrying the field now invites building for it.
- Tokens are never stored in the clear. Nothing in the database can be read back into a working link.

---

# Operational Risks

Not features. These are what can go wrong while nobody's watching.

## Deliverability

Email currently lands in Junk. Authentication is correct and verified — DKIM published, SPF on the sending subdomain, DMARC present — so there's nothing to fix. It's a new domain with no sending history, and it improves with age and volume.

If it's still bad after real traffic: replace the `_dmarc` CNAME with your own TXT record at `p=none` with a `rua=` address, read the reports for a week or two, then move to `p=quarantine` and later `p=reject`.

Never set `adkim=s` or `aspf=s`. SPF and DKIM live on the `send.` subdomain while the From address is at the apex, so strict alignment would turn passing mail into failing mail — and at `p=reject` that means invitations stop being delivered.

## Sending at scale

Resend allows ten requests a second. One exchange of thirteen people exceeded that and four emails were refused; sends are now paced to about five a second. Several exchanges drawing on the same morning is a different problem, and the pacing fix doesn't solve it. Watch for it before the next December.

## Unattended runs

Every part has worked in production, but the whole chain has never run on a schedule with nobody watching. The draw is the test. A failure emails the exchange's organizer address, so that needs to be an inbox somebody reads that day.

---

# Next — v1.1

Small, and each has a known cause.

- [ ] Retry a rate limit within the run rather than waiting an hour. A 429 means "slow down," not "something is wrong."
- [ ] Fire the sender immediately after queueing invitations, keeping the hourly job as the safety net. The organizer is sitting there having just clicked, and it's the one place the delay is visible.
- [ ] Let the organizer change their own details and whether they take part. Deliberately excluded for now: toggling participation adds or removes an invitee row and would silently take a registration and its restrictions with it.
- [ ] One home for the currency symbols. The budget label exists twice — TypeScript for the screen, SQL for the email — because the email's label is built in the database. Tests on both sides stop them drifting silently, but it's duplication.
- [ ] Check what importing a saved exchange does to a live one. Import writes to local state only, so it may appear to work and quietly do nothing. Unverified.

---

# Done — Somebody drops out after the draw

Built on 1 December 2026, in `0027_dropout_repair.sql`. The design
notes below are kept because they are the reasoning, not a plan:
every decision here is now load-bearing in code, and the measurement
in "Why the plain splice is not enough" is the thing most likely to
be mistaken for a bug by somebody reading it cold.

**Organizer screen:** on the invitation list, Remove becomes "Take
out of draw" once the draw has run. It shows a shape and a count,
asks for confirmation, then recomputes the plan server-side rather
than trusting what the browser was shown.

**Two things the notes below did not anticipate.** Every rewired
thread is emptied first: `messages` hangs off
`(exchange_id, giver_id)`, which a rewire leaves alone, so B's
conversation with the leaver would otherwise surface inside the
thread B now shares with somebody else, with the leaver's half
labelled as that person's own words. And `drawCompleteEmail` used to
tell organizers not to remove anybody and to get in touch instead;
that advice became false and now points at the page.

## Where it stood

Nobody could leave after the draw, and nobody could be removed.
`withdraw_registration` refuses and points the person at the
organizer; `remove_invitee` refuses as well. So the app's answer to a
dropout today is that people sort it out between themselves, and the
organizer is given no tool and no notification, because as far as the
app is concerned nothing happened.

Defensible, and at least honest rather than silently breaking a ring.
But a December exchange of any size will meet this.

## The repair, in principle

If X drops out, X was buying for A and B was buying for X. Splice
them: B now buys for A, and the ring closes with nobody else touched.

Elfster does exactly this, and documents it with the same worked
example in reverse: remove the middle person of a chain and the one
who drew them inherits who they drew. Their help pages describe it as
a targeted reassignment rather than a reshuffle of the group.

What makes it worth doing is how little it gives away.

- **A learns nothing.** They never knew who their giver was, so a
  change of giver is invisible.
- **B learns only that their person left**, which they would find out
  anyway.
- **The organizer can be told that X left and the match was
  repaired**, without being told who B or A are.

## Why the plain splice is not enough

Measured on 29 November 2026, running the real `findAssignment` 2,000
times with 13 people:

- **39.5% of draws contain at least one mutual pair** — two people
  buying for each other
- about 0.51 mutual pairs per draw on average

Re-run it with:

```
npm run smoke --silent && node -e '
const { findAssignment } = require("./.tmp-smoke/draw/assignment.js");
const people = Array.from({length: 13}, (_, i) => ({ id: "p"+i, name: "P"+i }));
let runs = 2000, withMutual = 0;
for (let r = 0; r < runs; r++) {
  const to = new Map((findAssignment(people, []).assignments ?? [])
    .map(p => [p.giverId, p.receiverId]));
  for (const [g, rcv] of to) if (to.get(rcv) === g) { withMutual++; break; }
}
console.log((100*withMutual/runs).toFixed(1) + "% have a mutual pair");
'
```

This happens because the draw is a bipartite matching: it finds any
valid assignment rather than chaining everybody into one ring. So in
roughly two exchanges in five, somebody is in a mutual pair — and if
that person drops out, the splice says B buys for B.

Elfster's documented rule has the same hole, and their pages say
nothing about it, nor about whether the splice re-checks exclusions.
Assume nothing either way; it may be handled in code and simplified
in the help text.

## The three tiers

1. **Splice.** B takes A, when A is not B and no restriction forbids
   it. Most cases.
2. **Three-way rotation.** When the splice fails — X and B were
   mutual, or a restriction forbids B giving to A — take another
   pairing C to D and rewire B to D, C to A. Two people's matches
   change instead of one, and the emails should say so.
3. **Refuse.** When neither works, tell the organizer why rather than
   inventing something. A small exchange with many restrictions can
   genuinely have no repair.

## The single-ring alternative, decided against

Weighed and dropped. See "Decided, Not Deferred" below for the
reasoning, which is short: mutual pairs are what a random draw looks
like, and the repair already handles them.

## Shape

- A function that, given an exchange and a person, works out the
  repair, checks it against the restrictions, and either applies it
  or explains why it cannot.
- It runs on the organizer's say-so, not the participant's: the
  participant asks, the organizer sees what the repair would be and
  confirms. The reason is timing — on draw day a reassignment is
  free; three weeks in, somebody owns a present for the wrong person.
- One notification to each affected giver, and one to the organizer
  confirming it is done. Nothing to A.
- **Make that email unmistakable.** Elfster's own help pages warn
  that once people know names have been drawn, a second email can
  read as a glitch and go unopened. A subject line that looks like
  the first one will be ignored by exactly the person who must act on
  it.
- The removed person's wishlist and preferences go, as they do
  before the draw. Their assignment rows go with the splice.

---

# Next — v2

- [ ] Portuguese, for the app and the emails. Browsers will offer to translate the pages; the emails stay English either way. Note a long-standing bug between React and Chrome's translator, which can blank a section where text and links are mixed in one sentence.
- [ ] Currency conversion, only for genuinely mixed exchanges. The free-text second budget line is the cheap answer; live rates need a paid API and are stale by the time anyone reads them.
- [ ] Explain why a draw can't resolve. The validation screen shows forbidden pairings beforehand and a failure emails the organizer, but working out which restriction made it impossible is still manual.

---

# Decided, Not Deferred

Recorded so they aren't reopened by accident.

- Messaging is off for a whole exchange or not at all.
- The organizer never receives a copy of an invitation — each carries the private link to that person's page. They get a receipt listing names and addresses instead.
- A participant's own restrictions are shown to the organizer but can't be undone by them.
- Quick Draw's two similar purpose cards stay as they are.
- **The ceremony names starters only, never each turn.** On exchange
  day the app says who begins; the room follows the chain by watching
  who hands a gift to whom, and the organizer taps again only when a
  loop closes. Announcing every turn was considered and dropped: the
  app cannot know the speed of play, and an organizer reading thirteen
  names off a phone is an organizer not at their own party. It also
  happens to be the version that reveals nothing - a starter is a
  random name among people whose turn has not come, which is a set the
  whole room can already see.
- **An exchange that runs the ceremony outs every giver, and the copy
  does not yet say so.** A participant's page promises that nobody
  finds out unless the giver chooses, which is true for a shipped
  exchange and false for one where people hand gifts over in a room.
  Left as is deliberately rather than reworded blind; the fix is
  probably different wording for an exchange with the ceremony turned
  on, not a change to the promise.
- No phone number is stored until SMS is real.
- **The draw stays a bipartite matching, not a single ring, and
  mutual pairs are allowed to happen.** Forcing one closed chain
  through everybody would make two people buying for each other
  structurally impossible, which is tempting because that is the case
  the simple splice cannot repair. It is the wrong trade twice over.
  A uniformly random permutation has an expected 0.5 mutual pairs
  whatever the size of the group — the chance any given pair is
  mutual falls at the same rate the number of pairs grows — and
  2,000 runs of the real `findAssignment` measured 0.51. The draw is
  already behaving like a genuinely random one, so excluding mutual
  pairs would be deliberately biasing it away from random and
  calling that a fix. Second, it would not even retire the
  three-way rotation: a restriction blocks the splice just as
  readily as a mutual pair does, and no ring structure prevents
  that. So it would mean rewriting a well-tested algorithm that has
  run a real exchange, to make the draw less random, and keeping the
  rotation code anyway.

  If this is ever reopened, the cheap version is not a ring: keep the
  matching, reject a result containing a mutual pair, and draw again.
  About 1.7 attempts on average, and it needs a cap, because with
  enough restrictions every valid assignment may contain one — and
  with two people it is the only possibility there is.

---

# Housekeeping

- [x] The cancel-registration button is hidden once the draw has run,
      rather than being offered and failing on click
- [ ] Two unused logo files, about 2.2 MB, still in the repo
- [ ] A `_to_delete/` folder holding stray files
- [ ] Two redundant `color-scheme` rules patching the date picker, now that the root follows the page theme
- [ ] Exchanges created before 25 November 2026 have no stored restrictions, because nothing ever saved them

---

# Future Ideas

- Previous-year exclusion logic — needs history across exchanges, which nothing currently keeps
- Spouse exclusion logic — largely covered by organizer-set restrictions today
- Multi-round exchanges
- Team exchanges
- Book recommendations
- Charity exchange events
- Corporate event templates
- Recurring annual exchanges

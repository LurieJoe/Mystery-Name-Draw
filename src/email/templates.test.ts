import {
  MANAGEMENT_LINK_WARNING,
  PERSONAL_LINK_WARNING,
  REMINDERS_NOTE,
  drawFailedEmail,
  formatEmailDate,
  drawReminderEmail,
  drawResultEmail,
  invitationEmail,
  messageWaitingEmail,
  registrationClosedEmail,
  registrationReminderEmail,
  drawCompleteEmail,
  dropoutRepairedEmail,
  eventReminderEmail,
  giverRevealedEmail,
  invitationsSentEmail,
  matchChangedEmail,
  revealPromptEmail,
  rollCallEmail,
  type Email,
} from "./templates.js";

let failed = 0;

function check(label: string, condition: boolean) {
  if (condition) {
    console.log(`  PASS  ${label}`);
  } else {
    console.log(`  FAIL  ${label}`);
    failed += 1;
  }
}

const LINK = "https://mysterynamedraw.com/#/me/TOKEN";
const MANAGE = "https://mysterynamedraw.com/#/manage/TOKEN";

const personal = {
  name: "Rowan",
  exchangeName: "Office Secret Santa",
  link: LINK,
};

const toParticipants: [string, Email][] = [
  ["invitation", invitationEmail({
    ...personal, organizerName: "Dana", registrationDeadline: "December 11",
    drawDate: "December 16", budget: "$25",
  })],
  ["registration reminder", registrationReminderEmail({
    ...personal, registrationDeadline: "December 11",
  })],
  ["registration closed", registrationClosedEmail({
    ...personal, drawDate: "December 16", people: 12,
  })],
  ["draw reminder", drawReminderEmail({ ...personal, drawDate: "December 16" })],
  ["draw result", drawResultEmail(personal)],
  ["message waiting", messageWaitingEmail(personal)],
  ["match changed", matchChangedEmail({ ...personal, because: "left" })],
  ["event reminder", eventReminderEmail({
    ...personal, eventDate: "December 20",
  })],
  ["reveal prompt", revealPromptEmail(personal)],
  ["giver revealed", giverRevealedEmail(personal)],
];

const toOrganizer: [string, Email][] = [
  ["draw complete", drawCompleteEmail({
    organizerName: "Dana", exchangeName: "Office Secret Santa", link: MANAGE,
    people: 12, drawDate: "December 16",
  })],
  ["invitations sent", invitationsSentEmail({
    organizerName: "Dana", exchangeName: "Office Secret Santa", link: MANAGE,
    recipients: [
      { name: "Rowan", email: "rowan@example.com" },
      { name: "Mina", email: "mina@example.com" },
    ],
  })],
  ["roll call", rollCallEmail({
    organizerName: "Dana", exchangeName: "Office Secret Santa", link: MANAGE,
    registered: 12, invited: 14, drawDate: "December 16",
  })],
  ["draw failed", drawFailedEmail({
    organizerName: "Dana", exchangeName: "Office Secret Santa", link: MANAGE,
    reason: "The restrictions leave no valid draw.",
  })],
  ["dropout repaired", dropoutRepairedEmail({
    organizerName: "Dana", exchangeName: "Office Secret Santa", link: MANAGE,
    leftName: "Mina", giversAffected: 1,
  })],
];

const all = [...toParticipants, ...toOrganizer];

console.log("\nEmail templates:\n");

check("a date is spelled out, not 12/16/2026",
  formatEmailDate("2026-12-16") === "December 16, 2026");
check("a single-digit day has no leading zero",
  formatEmailDate("2026-12-05") === "December 5, 2026");
check("January is not off by one",
  formatEmailDate("2027-01-01") === "January 1, 2027");
check("something that is not a date is left alone",
  formatEmailDate("soon") === "soon");
check("and neither is an empty one", formatEmailDate("") === "");

// The organizer's "the draw is done". The one email where a summary
// of who drew whom would feel natural to write, and the one thing
// the app exists to withhold from exactly this reader.
{
  const email = drawCompleteEmail({
    organizerName: "Dana", exchangeName: "Office Secret Santa", link: MANAGE,
    people: 12, drawDate: "December 16",
  });

  check(
    "the organizer is told the draw ran, and how many",
    email.body.includes("All 12 people have been matched")
  );

  check(
    "and told plainly that they cannot see the pairings either",
    email.body.includes("can't see who drew whom")
  );

  check(
    "and pointed at the page that takes somebody out properly",
    email.body.includes("take them out from")
      && email.body.includes("closes the gap")
  );

  check(
    "it carries the management link, not a personal one",
    email.body.includes(MANAGE) && !email.body.includes("/me/")
  );
}

// The organizer's record of a send. It must name who it reached and
// must not carry anybody's personal link, which is the one thing that
// would turn a receipt into a way of opening somebody else's page.
{
  const body = invitationsSentEmail({
    organizerName: "Dana", exchangeName: "Office Secret Santa", link: MANAGE,
    recipients: [
      { name: "Rowan", email: "rowan@example.com" },
      { name: "Mina", email: "mina@example.com" },
    ],
  }).body;

  check(
    "the organizer's receipt names who it went to",
    body.includes("Rowan - rowan@example.com") &&
      body.includes("Mina - mina@example.com")
  );

  check(
    "and counts them",
    invitationsSentEmail({
      organizerName: "Dana", exchangeName: "X", link: MANAGE,
      recipients: [{ name: "Rowan", email: "rowan@example.com" }],
    }).subject === "X: 1 person invited"
  );

  check(
    "and carries no personal link, only the management one",
    !body.includes("/me/") && body.includes(MANAGE)
  );
}

// The three facts an invitation carries sit on their own lines, so
// somebody reading on a phone can glance at them rather than parse a
// sentence. Pinned, because the natural thing to write is a sentence.
{
  const body = invitationEmail({
    ...personal, organizerName: "Dana", registrationDeadline: "December 11",
    drawDate: "December 16", budget: "$25",
  }).body;

  check(
    "an invitation puts each fact on its own line",
    body.includes("Register by: December 11\nDraw date: December 16\nBudget: $25")
  );

  check(
    "and not run together in a sentence",
    !body.includes("The draw is on December 16. Budget")
  );
}


for (const [name, email] of all) {
  check(`${name} has a subject`, email.subject.trim().length > 0);
  check(`${name} names the exchange in its subject`,
    email.subject.includes("Office Secret Santa"));
  check(`${name} carries its link`, email.body.includes("mysterynamedraw.com/#/"));
}

for (const [name, email] of toParticipants) {
  check(`${name} warns what the link gives away`,
    email.body.includes(PERSONAL_LINK_WARNING));
  check(`${name} signs off as the app, not as a person`,
    email.body.trimEnd().endsWith("Mystery Name Draw\nmysterynamedraw.com"));
}

for (const [name, email] of toOrganizer) {
  check(`${name} warns what the management link gives away`,
    email.body.includes(MANAGEMENT_LINK_WARNING));
  check(`${name} signs off from Joe`,
    email.body.includes("Joe"));
}

/*
 * Nothing ends on the link warning. It is a caution, and a message
 * that stops there reads as a telling-off rather than a goodbye.
 */
for (const [name, email] of toParticipants) {
  const body = email.body;
  const beforeSignoff = body.slice(0, body.lastIndexOf("---")).trimEnd();

  check(`${name} ends on something human`,
    !beforeSignoff.endsWith(PERSONAL_LINK_WARNING) &&
      !beforeSignoff.endsWith(REMINDERS_NOTE));
}

/*
 * The draw is one-way and the copy has to say so. The giver knows
 * exactly who they drew; the receiver never learns who drew them.
 * "Neither of you knows who the other is" was simply untrue.
 */
for (const [name, email] of all) {
  check(`${name} does not claim the anonymity runs both ways`,
    !/both directions|either of you|neither of you/i.test(email.body));
}

/*
 * Only the emails somebody can actually switch off offer to switch
 * them off. Telling a person they can stop the email that tells them
 * who they drew would be a promise this app does not keep.
 */
const SWITCHABLE = new Set([
  "registration reminder", "registration closed", "draw reminder",
]);

for (const [name, email] of all) {
  const offers = email.body.includes(REMINDERS_NOTE);

  check(
    SWITCHABLE.has(name)
      ? `${name} says how to turn reminders off`
      : `${name} doesn't offer to stop an email that arrives anyway`,
    offers === SWITCHABLE.has(name)
  );
}

for (const [name, email] of all) {
  if (!email.body.includes(REMINDERS_NOTE)) continue;

  check(`${name} says what still arrives`,
    /draw happens/.test(email.body) && /sends you a message/.test(email.body));
}

/*
 * "Restriction" means one particular thing in this app - who you would
 * rather not be matched with - and must not also turn up meaning
 * "limit". The one exception is the failure email, which passes the
 * database's own explanation through verbatim.
 */
for (const [name, email] of all) {
  if (name === "draw failed") continue;

  check(`${name} avoids the word "restriction"`,
    !/restrict/i.test(email.body));
}

// US spelling, and no stray British forms creeping in from anywhere.
for (const [name, email] of all) {
  check(`${name} uses US spelling`,
    !/honour|colour|apologise|organis(e|ed|ing)|recognise/i.test(email.body));
}

/*
 * The drawn name never appears in an email. drawResultEmail takes no
 * parameter that could carry it, which is the real guarantee; this
 * checks the template was not later given a way to.
 */
check(
  "the draw result email can't name who you drew",
  drawResultEmail.length === 1 &&
    !JSON.stringify(drawResultEmail(personal)).includes("Mina")
);

/*
 * The match-changed email has to survive being the second email
 * somebody gets about their match. Elfster's own help pages warn
 * that a follow-up looking like the first one is taken for a glitch
 * and goes unread - by precisely the person who has to act on it.
 */
{
  const changed = matchChangedEmail({ ...personal, because: "left" });
  const first = drawResultEmail(personal);

  check(
    "it does not reuse the subject of the email it follows",
    changed.subject !== first.subject
  );

  check(
    "and does not merely echo that a match is ready",
    !changed.subject.includes("is ready")
      && changed.subject.includes("has changed")
  );

  check(
    "it says outright that this is not the earlier email again",
    changed.body.includes("isn't a repeat")
  );

  check(
    "it withholds the new name, exactly as the first one did",
    matchChangedEmail.length === 1
      && !JSON.stringify(changed).includes("Mina")
      && changed.body.includes(LINK)
  );

  check(
    "and warns that the old conversation is gone",
    changed.body.includes("it's gone")
  );

  const reshuffled = matchChangedEmail({ ...personal, because: "reshuffled" });

  check(
    "somebody whose own person left is told that",
    changed.body.includes("has left")
  );

  check(
    "and somebody moved only to close the gap is told something else",
    !reshuffled.body.includes("The person you were buying for has left")
      && reshuffled.body.includes("including yours")
  );
}

/*
 * The organizer's receipt for a repair: who left, how many moved,
 * and nothing that adds up to a pairing.
 */
{
  const one = dropoutRepairedEmail({
    organizerName: "Dana", exchangeName: "Office Secret Santa", link: MANAGE,
    leftName: "Mina", giversAffected: 1,
  });
  const two = dropoutRepairedEmail({
    organizerName: "Dana", exchangeName: "Office Secret Santa", link: MANAGE,
    leftName: "Mina", giversAffected: 2,
  });

  check(
    "the organizer is told who left",
    one.subject.includes("Mina") && one.body.includes("Mina is out of")
  );

  check(
    "one person moving reads as one person",
    one.body.includes("One person's match changed")
  );

  check(
    "and two as two",
    two.body.includes("2 people's matches changed")
      && !two.body.includes("One person's")
  );

  check(
    "they are reminded they still cannot see the matches",
    one.body.includes("isn't something you can see")
  );

  check(
    "and it carries the management link, not a personal one",
    one.body.includes(MANAGE) && !one.body.includes("/me/")
  );
}

/*
 * The event reminder. Its reason for existing is the wishlist nudge,
 * not the date - anybody can see the date. If that paragraph ever
 * goes, the email is just a calendar notification nobody needed.
 */
{
  const email = eventReminderEmail({ ...personal, eventDate: "December 20" });

  check(
    "it says when the exchange is, in the subject",
    email.subject.includes("December 20")
  );

  check(
    "it tells them to go and buy the thing",
    email.body.includes("haven't picked up your gift yet")
  );

  check(
    "and sends them back to the wishlist before they do",
    email.body.includes("keep adding to their wishlist")
      && email.body.includes("rather not receive")
  );

  check(
    "it names nobody, like every other participant email",
    !email.body.includes("Mina") && email.body.includes(LINK)
  );
}

/*
 * The two halves of the reveal. Neither may carry a name: the one
 * asking is in the giver's inbox, and a subject line pairing two
 * people is the thing this app spends its life avoiding; the one
 * answering is about a name, which is exactly why the name belongs
 * on the page instead.
 */
{
  const ask = revealPromptEmail(personal);
  const told = giverRevealedEmail(personal);

  check(
    "the ask takes nothing that could name the other person",
    revealPromptEmail.length === 1
      && !JSON.stringify(ask).includes("Mina")
  );

  check(
    "it makes ignoring it a real answer",
    ask.body.includes("rather stay the mystery")
      && ask.body.includes("Ignore this and nothing happens")
  );

  check(
    "and promises the asking itself stays private",
    ask.body.includes("won't be told you were asked")
  );

  check(
    "the answer carries no name either, only the link",
    giverRevealedEmail.length === 1
      && !JSON.stringify(told).includes("Mina")
      && told.body.includes(LINK)
  );

  check(
    "and says why the name is not in it",
    told.body.includes("never \nin one before")
      || told.body.includes("never in one before")
  );

  check(
    "the two subjects cannot be mistaken for each other",
    ask.subject !== told.subject
  );
}

console.log(
  failed === 0
    ? `\nAll ${all.length} templates passed.\n`
    : `\n${failed} failed.\n`
);

if (failed > 0) process.exit(1);

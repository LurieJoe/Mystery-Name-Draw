// Generated from src/email/templates.ts by scripts/sync-shared.cjs. Do not edit:
// run `npm run sync:shared` after changing the original.

/**
 * What the emails say.
 *
 * Here rather than in the Edge Function so the words are typechecked,
 * linted, and testable like anything else, and so they can be read
 * without opening a Deno file. scripts/sync-shared.cjs copies this
 * where the function can be deployed with it.
 *
 * Plain functions and plain strings: no dependencies, because this
 * runs under Deno as well as Node.
 */

export type Email = { subject: string; body: string };

const MONTHS = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

/**
 * A date as an email should write it.
 *
 * Not toLocaleDateString, which the app uses on screen: that reads
 * the locale of whatever is rendering, and in an Edge Function that
 * is a server in Virginia rather than the person holding the phone.
 * "12/16/2026" also means two different days depending on who is
 * reading it, and a draw date is exactly the wrong thing to be
 * ambiguous about.
 */
export function formatEmailDate(iso: string): string {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec((iso ?? "").trim());

  if (!match) {
    return iso ?? "";
  }

  const [, year, month, day] = match;

  return `${MONTHS[Number(month) - 1]} ${Number(day)}, ${year}`;
}

export type Personal = {
  /** What they are called, as they typed it. */
  name: string;
  exchangeName: string;
  /** Their own link, token and all. */
  link: string;
};

// --------------------------------------------------------------------
// Sign-offs
//
// Two, because these emails reach two different relationships. The
// organizer chose this app, set the exchange up, and is the person
// who would write back; hearing from a name is right for them.
// A participant joined somebody else's office party and may not know
// the exchange runs on a product at all - to them a stranger's first
// name at the bottom of an email is a puzzle, and the product name
// answers the question they are actually asking, which is what this
// is.
// --------------------------------------------------------------------

const PARTICIPANT_SIGNOFF = ["Mystery Name Draw", "mysterynamedraw.com"];

const ORGANIZER_SIGNOFF = ["Happy shopping,", "Joe", "mysterynamedraw.com"];

/**
 * The warning that goes on every email carrying a personal link.
 *
 * Said plainly and in terms of what the other person could do, not in
 * terms of security. "Treat it like a password" means nothing to
 * somebody who shares passwords; "they will see the name you drew"
 * means something to everybody.
 *
 * Deliberately avoids the word "restriction", which in this app means
 * a particular thing - who you would rather not be matched with - and
 * should not also mean "limit".
 *
 * Says nothing about the token expiring. It does, thirty days after
 * the draw, and that protects people whether or not they know about
 * it. Explaining it would add a sentence about how the app works to
 * an email that is otherwise about them.
 */
export const PERSONAL_LINK_WARNING =
  "This link is yours alone. Anyone who opens it lands on your page, " +
  "where they can see the name you drew, read your wishlist, and " +
  "change or delete anything there. So if you forward this email or " +
  "paste the link somewhere, you're handing all of that over.";

/**
 * What opting out does and does not stop.
 *
 * Said on the emails somebody can turn off, and on the page where
 * they turn them off, in the same words both times. The point is that
 * "unsubscribe" normally means silence, and here it does not: the two
 * emails they registered in order to receive still arrive, and
 * somebody who expects total silence would otherwise be surprised by
 * the one that matters most.
 */
export const REMINDERS_NOTE =
  "Not interested in nudges like this one? Turn reminders off on " +
  "your page. We'll still tell you when the draw happens and you " +
  "have a name to buy for, and when somebody in the exchange sends " +
  "you a message, because those are the ones you joined for.";

/** The same, for the screen where the choice is made. */
export const REMINDERS_OFF_CONFIRMATION =
  "Reminders are off. We'll still email you when the draw happens " +
  "and you have somebody to buy for, and when somebody sends you " +
  "message. Deadline nudges and updates stay off.";

/** The same idea for the organizer, whose link does more. */
export const MANAGEMENT_LINK_WARNING =
  "This link is how you manage this exchange, and it's the only way " +
  "in. Whoever opens it can rename the exchange, remove people, and " +
  "change the dates. They still can't see who drew whom, because " +
  "nobody can.";

/*
 * Every participant email ends on a warning about the link, which
 * reads as a telling-off rather than a goodbye. The closing goes
 * after it, so the last thing somebody reads is a human one.
 */
function compose(
  lines: string[],
  signoff: string[],
  closing?: string
): string {
  return [
    ...lines,
    ...(closing ? ["", closing] : []),
    "",
    "---",
    "",
    ...signoff,
  ].join("\n");
}

// --------------------------------------------------------------------
// To participants
// --------------------------------------------------------------------

/** You have been added to an exchange, and need to register. */
export function invitationEmail(
  details: Personal & {
    organizerName: string;
    registrationDeadline: string;
    drawDate: string;
    budget: string;
  }
): Email {
  return {
    subject: `${details.organizerName} added you to ${details.exchangeName}`,
    body: compose(
      [
        `Hi ${details.name},`,
        ``,
        `${details.organizerName} is running a gift exchange called ` +
          `${details.exchangeName}, and you're in it.`,
        ``,
        `Register here:`,
        details.link,
        ``,
        `It takes a minute, there's no account and no password, and ` +
          `what you write is a wishlist for whoever draws your name. ` +
          `They see it; you never find out who they are.`,
        ``,
        // Three separate facts, so three lines. Run together in a
        // sentence they are something to parse; stacked they are
        // something to glance at, which is what somebody does with an
        // invitation on a phone.
        `Register by: ${details.registrationDeadline}`,
        `Draw date: ${details.drawDate}`,
        `Budget: ${details.budget}`,
        ``,
        PERSONAL_LINK_WARNING,
      ],
      PARTICIPANT_SIGNOFF,
      "See you in the draw."
    ),
  };
}

/** The deadline is close and you have not registered. */
export function registrationReminderEmail(
  details: Personal & { registrationDeadline: string }
): Email {
  return {
    subject: `Last call: ${details.exchangeName} closes ${details.registrationDeadline}`,
    body: compose(
      [
        `Hi ${details.name},`,
        ``,
        `Registration for ${details.exchangeName} closes on ` +
          `${details.registrationDeadline}, and you aren't in yet.`,
        ``,
        `Takes a minute:`,
        details.link,
        ``,
        `If you'd rather sit this one out, you can ignore this ` +
          `and nothing happens.`,
        ``,
        PERSONAL_LINK_WARNING,
        ``,
        REMINDERS_NOTE,
      ],
      PARTICIPANT_SIGNOFF,
      "Hope you can make it."
    ),
  };
}

/**
 * Registration has closed, and the thing that opens is worth an email.
 *
 * Only sent where there is actually a window: an exchange drawing too
 * soon after its deadline has none, and promising one would be the
 * same lie the registration screens were told to stop telling.
 */
export function registrationClosedEmail(
  details: Personal & { drawDate: string; people: number }
): Email {
  return {
    subject: `${details.exchangeName}: ${details.people} people are in`,
    body: compose(
      [
        `Hi ${details.name},`,
        ``,
        `Registration for ${details.exchangeName} has closed with ` +
          `${details.people} people taking part. The draw is on ` +
          `${details.drawDate}.`,
        ``,
        `Until then you can say who you'd rather not be matched ` +
          `with. Now that the list is final, it's worth a look:`,
        details.link,
        ``,
        `These are preferences rather than guarantees. The draw ` +
          `honors every one it can, but enough of them together can ` +
          `make a draw impossible.`,
        ``,
        PERSONAL_LINK_WARNING,
        ``,
        REMINDERS_NOTE,
      ],
      PARTICIPANT_SIGNOFF,
      "Not long now."
    ),
  };
}

/** The draw is close; last chance to change anything. */
export function drawReminderEmail(
  details: Personal & { drawDate: string }
): Email {
  return {
    subject: `${details.exchangeName} draws on ${details.drawDate}`,
    body: compose(
      [
        `Hi ${details.name},`,
        ``,
        `${details.exchangeName} draws on ${details.drawDate}. After ` +
          `that, everyone has a name and nothing can be changed.`,
        ``,
        `Worth a last look at your wishlist, and at who you'd ` +
          `rather not be matched with:`,
        details.link,
        ``,
        PERSONAL_LINK_WARNING,
        ``,
        REMINDERS_NOTE,
      ],
      PARTICIPANT_SIGNOFF,
      "Nearly there."
    ),
  };
}

/** The one that matters: who you are buying for. */
export function drawResultEmail(details: Personal): Email {
  return {
    subject: `Your match for ${details.exchangeName} is ready`,
    body: compose(
      [
        `Hi ${details.name},`,
        ``,
        `The draw for ${details.exchangeName} has happened, and you ` +
          `have somebody to buy for.`,
        ``,
        `Open your page to see who:`,
        details.link,
        ``,
        `The name isn't in this email on purpose. Email gets ` +
          `forwarded, searched, and left open on screens, and this ` +
          `is the one thing in the exchange that's supposed to stay ` +
          `between you and the app.`,
        ``,
        `While you're there you can read their wishlist, see what ` +
          `they'd rather not receive, and send them a message. ` +
          `They'll know it came from whoever drew their name, but ` +
          `not that it's you.`,
        ``,
        PERSONAL_LINK_WARNING,
      ],
      PARTICIPANT_SIGNOFF,
      "Have fun with it."
    ),
  };
}

/**
 * Somebody has written to you.
 *
 * Says nothing about who, or which direction. The app shows that, in
 * the only place it can be shown safely. An email that said "the
 * person you are buying for has written" would be a small leak to
 * anyone who sees the subject line over a shoulder.
 */
export function messageWaitingEmail(details: Personal): Email {
  return {
    subject: `A message about ${details.exchangeName}`,
    body: compose(
      [
        `Hi ${details.name},`,
        ``,
        `Somebody in ${details.exchangeName} has sent you a message.`,
        ``,
        `Read it here:`,
        details.link,
        ``,
        `It only goes one way: whoever drew a name knows whose it ` +
          `is, and the person whose name was drawn never finds out ` +
          `who drew it. Replying doesn't change that either way.`,
        ``,
        PERSONAL_LINK_WARNING,
      ],
      PARTICIPANT_SIGNOFF,
      "Worth a look."
    ),
  };
}

// --------------------------------------------------------------------
// To the organizer
// --------------------------------------------------------------------

/** Registration closed: who came, and who did not. */
/**
 * The draw ran, to the organizer.
 *
 * They set the thing up, chose the date, and chased the
 * registrations, and until now the most important moment in the
 * exchange happened in silence unless they were taking part - and
 * then they only got the participant's email, which says nothing
 * about the exchange as a whole. An organizer sitting it out had no
 * way to know it had worked at all.
 *
 * It carries a count and nothing about who drew whom. That is the
 * one temptation to resist here: a "draw complete" summary is
 * exactly where pairings would feel natural, and the whole app rests
 * on the organizer never seeing them.
 */
export function drawCompleteEmail(details: {
  organizerName: string;
  exchangeName: string;
  link: string;
  people: number;
  drawDate: string;
}): Email {
  return {
    subject: `${details.exchangeName}: the draw is done`,
    body: compose(
      [
        `Hi ${details.organizerName},`,
        ``,
        `${details.exchangeName} drew on ${details.drawDate}. All ` +
          `${details.people} people have been matched and emailed, ` +
          `and each of them can now see the one name they're buying ` +
          `for.`,
        ``,
        `You can't see who drew whom, and neither can anybody else. ` +
          `That's the point of it, and it holds for you too.`,
        ``,
        `Your management page:`,
        details.link,
        ``,
        `If somebody can't take part after all, take them out from ` +
          `your management page rather than having people swap ` +
          `between themselves. There's a person shopping for them ` +
          `and a person they're shopping for, and the page closes ` +
          `the gap around both - or tells you plainly when it can't.`,
        ``,
        MANAGEMENT_LINK_WARNING,
      ],
      ORGANIZER_SIGNOFF
    ),
  };
}

/**
 * The event is nearly here, so go and buy the thing.
 *
 * The only reminder that fires after the draw, and the only one
 * about the gift rather than a deadline. Its real work is the second
 * paragraph: wishlists can be edited right up to the event, and the
 * person buying has no reason to look again unless something tells
 * them to. A gift bought the day after somebody wrote "please, no
 * more candles" is the exact failure this prevents.
 */
export function eventReminderEmail(
  details: Personal & { eventDate: string }
): Email {
  return {
    subject: `${details.exchangeName} is on ${details.eventDate}`,
    body: compose(
      [
        `Hi ${details.name},`,
        ``,
        `${details.exchangeName} is on ${details.eventDate}. If you ` +
          `haven't picked up your gift yet, this is the moment.`,
        ``,
        `Before you buy, it's worth opening your page one more time:`,
        details.link,
        ``,
        `The person you drew can keep adding to their wishlist right ` +
          `up to the day, and they may have said something about what ` +
          `they'd rather not receive. Both are on that page, and both ` +
          `are easier to read now than to guess at in a shop.`,
        ``,
        PERSONAL_LINK_WARNING,
      ],
      PARTICIPANT_SIGNOFF,
      "Happy shopping."
    ),
  };
}

/**
 * May we say it was you?
 *
 * Asked of the giver the morning after the event, and the only email
 * in the app whose whole purpose is to collect an answer. It names
 * nobody - not even the person they bought for, whom they obviously
 * know - because the giver's inbox is as readable over a shoulder as
 * anybody else's, and a subject line pairing two names is the one
 * thing this app spends its whole life avoiding.
 *
 * It has to be easy to ignore. Somebody who would rather stay
 * unknown should be able to delete it and have that be the end of
 * it, which is why nothing here says "confirm" or asks twice.
 */
export function revealPromptEmail(details: Personal): Email {
  return {
    subject: `${details.exchangeName}: may we say it was you?`,
    body: compose(
      [
        `Hi ${details.name},`,
        ``,
        `${details.exchangeName} has happened, and the person you ` +
          `bought for doesn't know it was you unless you were ` +
          `standing in front of them when they opened it.`,
        ``,
        `If you'd like them to know, your page has a button that ` +
          `tells them:`,
        details.link,
        ``,
        `They can then thank you, or send you a photo of the thing ` +
          `in use, which is usually the reason somebody asks.`,
        ``,
        `And if you'd rather stay the mystery, that's a perfectly ` +
          `good answer. Ignore this and nothing happens - we won't ` +
          `ask again, and they won't be told you were asked.`,
        ``,
        PERSONAL_LINK_WARNING,
      ],
      PARTICIPANT_SIGNOFF,
      "Entirely up to you."
    ),
  };
}

/**
 * They said yes, to the receiver who wondered.
 *
 * No name, like every other participant email. The name is the whole
 * point of this one, which is exactly why it belongs on the page and
 * not in an inbox: this email has done its job if it gets somebody
 * to open the link.
 */
export function giverRevealedEmail(details: Personal): Email {
  return {
    subject: `${details.exchangeName}: your gift-giver said who they are`,
    body: compose(
      [
        `Hi ${details.name},`,
        ``,
        `Whoever drew your name in ${details.exchangeName} has agreed ` +
          `to be named, so you can find out who bought your gift.`,
        ``,
        `It's on your page:`,
        details.link,
        ``,
        `Not in this email, for the same reason their name was never ` +
          `in one before.`,
        ``,
        PERSONAL_LINK_WARNING,
      ],
      PARTICIPANT_SIGNOFF,
      "Go and say thank you."
    ),
  };
}

/**
 * Your match changed, after you were already told your match.
 *
 * The hardest email in the app to get read. Everybody has already
 * had "your match is ready", and a second email about matches days
 * later reads as a duplicate or a glitch - so it gets skimmed by
 * exactly the person who has to act on it. Hence a subject that
 * announces a change and deliberately does not rhyme with the first
 * one, and a line inside saying this is not a repeat.
 *
 * No name in it, for the same reason drawResultEmail carries none.
 */
export function matchChangedEmail(
  details: Personal & { because: "left" | "reshuffled" }
): Email {
  const why =
    details.because === "left"
      ? `The person you were buying for has left ${details.exchangeName}, ` +
        `so you've been given somebody else instead.`
      : `Somebody has left ${details.exchangeName}, and closing the gap ` +
        `meant moving a couple of matches around - including yours.`;

  return {
    subject: `Important: your match for ${details.exchangeName} has changed`,
    body: compose(
      [
        `Hi ${details.name},`,
        ``,
        why,
        ``,
        `Please open your page and check who you're buying for now:`,
        details.link,
        ``,
        `Worth doing even if you think you know - this isn't a repeat ` +
          `of the earlier email, and the name really has changed.`,
        ``,
        `The name isn't in this email, for the same reason it wasn't ` +
          `in the first one.`,
        ``,
        `If you'd written anything in your old conversation, it's ` +
          `gone. The thread belonged to the match that ended, and ` +
          `keeping it would have shown one person's words to another.`,
        ``,
        PERSONAL_LINK_WARNING,
      ],
      PARTICIPANT_SIGNOFF,
      "Sorry for the shuffle."
    ),
  };
}

/**
 * Somebody left and the draw was closed up again, to the organizer.
 *
 * In the same terms they confirmed it in: who left, and how many
 * people had to move. Never which people, and never what they moved
 * to. The organizer could not see the pairings before somebody
 * dropped out and this is not the email that changes that.
 */
export function dropoutRepairedEmail(details: {
  organizerName: string;
  exchangeName: string;
  link: string;
  leftName: string;
  giversAffected: number;
}): Email {
  const moved =
    details.giversAffected === 1
      ? `One person's match changed as a result, and they've been ` +
        `emailed about it.`
      : `${details.giversAffected} people's matches changed as a ` +
        `result, and they've each been emailed about it.`;

  return {
    subject: `${details.exchangeName}: ${details.leftName} is out, and the draw is closed up`,
    body: compose(
      [
        `Hi ${details.organizerName},`,
        ``,
        `${details.leftName} is out of ${details.exchangeName}, and ` +
          `the draw has been closed back up around them. Everybody ` +
          `still has exactly one person to buy for, and one person ` +
          `buying for them.`,
        ``,
        moved,
        ``,
        `Which matches moved isn't something you can see, the same ` +
          `as before. ${details.leftName}'s page no longer opens, ` +
          `and the wishlist they'd written is gone.`,
        ``,
        `Your management page:`,
        details.link,
        ``,
        MANAGEMENT_LINK_WARNING,
      ],
      ORGANIZER_SIGNOFF
    ),
  };
}

/**
 * A record of invitations going out, to the organizer who sent them.
 *
 * Not a copy of the invitation. Each one carries the private link
 * that opens that person's own page and shows who they drew, so
 * forwarding one to anybody - the organizer included - would hand
 * over somebody else's. This lists who it went to and nothing more.
 */
export function invitationsSentEmail(details: {
  organizerName: string;
  exchangeName: string;
  link: string;
  /** Who it went to this time, in the order they were sent. */
  recipients: { name: string; email: string }[];
}): Email {
  const count = details.recipients.length;
  const people = count === 1 ? "1 person" : `${count} people`;

  return {
    subject: `${details.exchangeName}: ${people} invited`,
    body: compose(
      [
        `Hi ${details.organizerName},`,
        ``,
        `${people} ${count === 1 ? "has" : "have"} just been invited ` +
          `to ${details.exchangeName}. Each one got a private link of ` +
          `their own, so there's no code for them to type.`,
        ``,
        `Who it went to:`,
        ...details.recipients.map(
          (person) => `  ${person.name} - ${person.email}`
        ),
        ``,
        `If an address looks wrong, fix it on your management page ` +
          `and send again. They'll get a fresh link and the old one ` +
          `stops working.`,
        ``,
        `Your management page:`,
        details.link,
        ``,
        MANAGEMENT_LINK_WARNING,
      ],
      ORGANIZER_SIGNOFF
    ),
  };
}

export function rollCallEmail(details: {
  organizerName: string;
  exchangeName: string;
  link: string;
  registered: number;
  invited: number;
  drawDate: string;
}): Email {
  const missing = details.invited - details.registered;

  return {
    subject: `${details.exchangeName}: registration closed`,
    body: compose(
      [
        `Hi ${details.organizerName},`,
        ``,
        `Registration for ${details.exchangeName} has closed. ` +
          `${details.registered} of the ${details.invited} people you ` +
          `invited registered.`,
        missing > 0
          ? `\n${missing} didn't, and won't be in the draw. If ` +
            `that's a surprise, you can reopen registration from ` +
            `your management page and tell them to try again.`
          : `\nEverybody you invited is in.`,
        ``,
        `The draw runs on ${details.drawDate}, in the morning. You ` +
          `don't have to do anything to make it happen.`,
        ``,
        `Your management page:`,
        details.link,
        ``,
        MANAGEMENT_LINK_WARNING,
      ],
      ORGANIZER_SIGNOFF
    ),
  };
}

/**
 * The draw could not be made.
 *
 * The one email that asks the organizer to do something, so it says
 * what and why rather than that something went wrong.
 */
export function drawFailedEmail(details: {
  organizerName: string;
  exchangeName: string;
  link: string;
  reason: string;
}): Email {
  return {
    subject: `${details.exchangeName} couldn't be drawn`,
    body: compose(
      [
        `Hi ${details.organizerName},`,
        ``,
        `The draw for ${details.exchangeName} ran this morning and ` +
          `couldn't produce a valid result.`,
        ``,
        details.reason,
        ``,
        `Nothing has been sent to anybody, and nobody has been ` +
          `matched. The draw will try again every hour, so fixing ` +
          `the cause is all that's needed - there's no button to ` +
          `press afterwards.`,
        ``,
        `Your management page:`,
        details.link,
        ``,
        MANAGEMENT_LINK_WARNING,
      ],
      ORGANIZER_SIGNOFF
    ),
  };
}

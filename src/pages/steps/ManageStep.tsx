import { useState } from "react";
import MessagingSetting from "./MessagingSetting";
import RegistrationSummary from "./RegistrationSummary";
import OpenJoinSetting from "./OpenJoinSetting";
import SendInvitations from "./SendInvitations";
import { useExchangeContext } from "../../exchange/context";

/** Step 5: registration status, event code, and templates. */
export default function ManageStep() {
  const {
    eventName,
    setCurrentStep,
    registrationOpen,
    changeRegistrationOpen,
    changeEventCode,
    eventDate,
    changeEventDate,
    remindBeforeEventDate,
    changeEventReminder,
    turnsCalled,
    turnsRemaining,
    turnsDone,
    startNextTurn,
    resetTurns,
    drawDate,
    drawn,
    saving,
    exportExchange,
    managementLink,
  } = useExchangeContext();

  const [linkCopied, setLinkCopied] = useState(false);

  return (
      <div className="wizard-card">

        <div className="exchange-title-section">
          <h3>{eventName}</h3>
        </div>

        <h2>Manage Exchange</h2>

        <RegistrationSummary />

        <p className="step-description">
        Manage participant restrictions, registration settings, and draw options for this exchange.
        </p>
        <SendInvitations />

        <h3>Who the registration link works for</h3>

        <OpenJoinSetting />

        <h3>Messages between participants</h3>

        <MessagingSetting />

        <hr />

        {/*
          * Exchange day itself. Only appears once there is a draw to
          * run a ceremony for.
          */}
        {drawn && (
          <>
            <h3>On the day</h3>

            <p className="helper-text">
              Somebody has to go first. Tap for a name, and from there
              the room carries itself: whoever they hand a gift to goes
              next, then whoever <em>that</em> person hands to, and so
              on. Eventually it comes back around to someone who's
              already been - that's when you tap again.
            </p>

            {turnsCalled.length > 0 && (
              <ol className="turn-called">
                {turnsCalled.map((name, index) => (
                  <li key={`${name}-${index}`}>
                    {index === turnsCalled.length - 1 ? (
                      <strong>{name}</strong>
                    ) : (
                      name
                    )}
                  </li>
                ))}
              </ol>
            )}

            {turnsDone ? (
              <p className="helper-text" role="status">
                That's everybody. Enjoy the rest of it.
              </p>
            ) : (
              <button
                type="button"
                className="primary-button"
                disabled={saving}
                onClick={() => void startNextTurn()}
              >
                {turnsCalled.length === 0
                  ? "Who goes first?"
                  : "Who goes next?"}
              </button>
            )}

            {turnsCalled.length > 0 && (
              <>
                {!turnsDone && turnsRemaining !== null && (
                  <p className="helper-text">
                    {turnsRemaining === 1
                      ? "One person still to go."
                      : `${turnsRemaining} people still to go.`}
                  </p>
                )}

                <button
                  type="button"
                  className="secondary-button"
                  disabled={saving}
                  onClick={() => void resetTurns()}
                >
                  Start the order over
                </button>
              </>
            )}

            <hr />
          </>
        )}

        <h3>Exchange date</h3>

        {/*
          * Editable after the draw, unlike every other date. The ones
          * the draw was made from are settled; this one is not, and an
          * exchange that has already run is the likeliest to want it -
          * it's what lets somebody ask who bought for them afterward.
          */}
        <label>
          When the gifts change hands
          <input
            type="date"
            value={eventDate}
            min={drawDate || undefined}
            disabled={saving}
            onChange={(e) => void changeEventDate(e.target.value)}
          />
        </label>

        {eventDate && (
          <label className="checkbox-inline">
            <input
              type="checkbox"
              checked={remindBeforeEventDate}
              disabled={saving}
              onChange={(e) =>
                void changeEventReminder(e.target.checked)
              }
            />
            Remind participants to buy their gift two days before
          </label>
        )}

        <p className="helper-text">
          {drawn
            ? eventDate
              ? "Participants will be nudged to buy their gift beforehand, and the morning after, each of them is asked whether they're happy to be named to the person they bought for. Nobody is named without saying yes, and you're never told who said what."
              : "Optional. Set it and participants get a nudge to buy their gift beforehand - and afterward, anyone who wants to know who bought for them can ask. Worth doing if people aren't all in the same room."
            : "Optional, and you can set or change it later, including after the draw."}
        </p>

        <hr />

        <h3>Event Management</h3>

    <div className="event-management">

    <p
      className={`registration-status ${
        registrationOpen ? "open" : "closed"
      }`}
    >
      Registration:
      <strong>
        {registrationOpen ? " Open" : " Closed"}
      </strong>
    </p>

    <div className="event-management-actions">
      <br /><br />

      <button
      type="button"
      className="secondary-button"
      onClick={() => setCurrentStep(1)}
    >
      Edit Exchange
    </button>

      <button
        type="button"
        className="secondary-button"
        disabled={saving}
        onClick={() => {
          if (registrationOpen) {
            const confirmed = window.confirm(
              "Close registration?\n\nNew participants will no longer be able to join this event."
            );

            if (confirmed) {
              void changeRegistrationOpen(false);
            }
          } else {
            void changeRegistrationOpen(true).then((result) => {
              // Reopening cannot undo a date that has gone by, and the
              // button would otherwise look as though it had worked.
              if (result.ok && "deadlinePassed" in result &&
                  result.deadlinePassed && !result.open) {
                window.alert(
                  "The registration deadline has already passed, so registration stays closed. Move the deadline under Edit Exchange to reopen it."
                );
              }
            });
          }
        }}
      >
        {registrationOpen
          ? "Close Registration"
          : "Reopen Registration"}
      </button>

      <button
        type="button"
        className="secondary-button"
        disabled={saving}
        onClick={() => {
          const confirmed = window.confirm(
            "Generate a new event code?\n\nThe shared registration link stops working immediately. Personal links already emailed to people keep working."
          );

          if (confirmed) {
            void changeEventCode();
          }
        }}
      >
        Generate New Code
      </button>

      <button
        type="button"
        className="secondary-button"
        onClick={exportExchange}
      >
        Save as Template
      </button>

      {managementLink && (
        <button
          type="button"
          className="secondary-button"
          onClick={() => {
            void navigator.clipboard?.writeText(managementLink);
            setLinkCopied(true);
            setTimeout(() => setLinkCopied(false), 2000);
          }}
        >
          {linkCopied ? "\u2713 Copied!" : "Copy Management Link"}
        </button>
      )}
    </div>
    </div>

        <div className="wizard-navigation">

          <button
            type="button"
            className="back-button"
            onClick={() => setCurrentStep(4)}
          >
            ← Back
          </button>

          <button
            type="button"
            className="continue-button"
            onClick={() => setCurrentStep(6)}
          >
            Draw Validation →
          </button>

        </div>

      </div>
  );
}

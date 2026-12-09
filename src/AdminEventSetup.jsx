import { useRef, useState } from "react";
import { INITIAL_VOUCHERS, localDate } from "./eventStore.js";
import { createEvent } from "./lib/liveEventStore.js";
import { Dialog, TextField } from "./ui.jsx";

function eventLink(role, event) {
  const url = new URL("/", window.location.origin);
  url.searchParams.set("backend", "1");
  url.searchParams.set("role", role);
  if (!event.isDefault) url.searchParams.set("event", event.id);
  return url.href;
}

const eventDateFormat = new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", year: "numeric", timeZone: "UTC" });

// "2026-12-12" -> "12 Dec 2026". Unparseable values are shown as given.
export function formatEventDate(value) {
  const date = new Date(`${value}T00:00:00Z`);
  return Number.isNaN(date.getTime()) ? String(value ?? "") : eventDateFormat.format(date);
}

// The top bar's event chip; it opens EventSwitcher.
export function EventButton({ event, onOpen }) {
  return (
    <button type="button" className="event-switch" aria-haspopup="dialog" onClick={onOpen}>
      <span className="visually-hidden">Event: </span>
      <span className="event-switch-name">{event.name}</span>
      <span className="event-switch-date">{formatEventDate(event.date)}</span>
      <span className="event-switch-chevron" aria-hidden="true">
        <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" strokeWidth="2.5"
          strokeLinecap="round" strokeLinejoin="round"><path d="M7 10l5 5 5-5" /></svg>
      </span>
    </button>
  );
}

export function EventSwitcher({ event, events, onCreate, close }) {
  const today = localDate(Date.now());
  return (
    <Dialog titleId="event-switcher-title" onClose={close} className="event-switcher">
      <div className="event-switcher-header">
        <h2 id="event-switcher-title">Your events</h2>
        <button type="button" className="event-switcher-close" aria-label="Close" onClick={close}>
          <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="2.5"
            strokeLinecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18" /></svg>
        </button>
      </div>
      <ul className="event-switcher-grid">
        {events.map((item) => {
          const current = item.id === event.id;
          const status = current ? "Open now" : item.date >= today ? "Upcoming" : "Past";
          return (
            <li key={item.id}>
              <button type="button" className="event-card" aria-current={current ? "true" : undefined}
                onClick={() => current ? close() : window.location.assign(eventLink("admin", item))}>
                <span className="event-card-status">{status}</span>
                <strong>{item.name}</strong>
                <span className="event-card-date">{formatEventDate(item.date)}</span>
              </button>
            </li>
          );
        })}
        <li>
          <button type="button" className="event-card event-card-new" onClick={onCreate}>+ New event</button>
        </li>
      </ul>
      {!event.usesCards && (
        <a className="event-switcher-link" href={eventLink("bartender", event)}>Open the web bartender (rehearsal)</a>
      )}
    </Dialog>
  );
}

export function EventDialog({ close }) {
  const requestId = useRef(null);
  const pending = useRef(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");

  async function submit(event) {
    event.preventDefault();
    if (pending.current) return;
    const values = new FormData(event.currentTarget);
    const name = values.get("name").trim();
    const date = values.get("date");
    if (!name || !date) {
      setError("Enter an event name and date.");
      return;
    }
    pending.current = true;
    setSaving(true);
    setError("");
    try {
      requestId.current ??= crypto.randomUUID();
      const created = await createEvent(requestId.current, name, date, INITIAL_VOUCHERS);
      window.location.assign(eventLink("admin", created));
    } catch (issue) {
      setError(issue.message || "Couldn’t create the event. Try again.");
      pending.current = false;
      setSaving(false);
    }
  }

  return (
    <Dialog titleId="event-dialog-title" onClose={() => { if (!saving) close(); }} className="bottom-sheet admin-dialog">
      <div className="sheet-handle" aria-hidden="true" />
      <h2 id="event-dialog-title">New event</h2>
      <form className="admin-form" onSubmit={submit}>
        <TextField label="Event name" name="name" maxLength={100} />
        <TextField label="Event date" name="date" type="date" defaultValue={localDate(Date.now())} />
        <p className="screen-description">Staff start with five drinks. Managers have an uncapped allowance.</p>
        {error && <p className="field-error" role="alert">{error}</p>}
        <div className="admin-form-actions">
          <button className="button button-secondary" type="button" disabled={saving} onClick={close}>Cancel</button>
          <button className="button button-primary" disabled={saving}>{saving ? "Creating…" : "Create event"}</button>
        </div>
      </form>
    </Dialog>
  );
}

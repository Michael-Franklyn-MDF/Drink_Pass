import { useEffect, useState } from "react";
import { formatEventDate } from "./AdminEventSetup.jsx";
import { manageGuestCard } from "./lib/liveEventStore.js";
import { Dialog } from "./ui.jsx";

// Fetches the guest's signed QR and draws it into a printable card (design 2).
async function requestCard(event, guest, action, expectedCard) {
  const card = await manageGuestCard(event.id, guest.id, action, expectedCard);
  if (!card) return null;
  if (card.expired) return card;
  const [{ default: QRCode }, { drawCard }] = await Promise.all([import("qrcode"), import("./cardImage.js")]);
  const canvas = await drawCard(document.createElement("canvas"), QRCode, {
    fullName: guest.fullName, staffId: guest.identifier, department: guest.department, cardType: card.cardType, qr: card.qr,
  }, { name: event.name, date: formatEventDate(event.date) });
  return { ...card, image: canvas.toDataURL("image/png") };
}

export default function GuestCardDialog({ event, guest, close }) {
  const [card, setCard] = useState(null);
  const [busy, setBusy] = useState(true);
  const [confirming, setConfirming] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [loadVersion, setLoadVersion] = useState(0);

  // Admin re-polls every 2 s, so depend on the printed fields rather than the objects.
  const { id: eventId, name: eventName, date: eventDate } = event;
  const { id: guestId, fullName, identifier, department } = guest;
  useEffect(() => {
    let current = true;
    async function load() {
      try {
        const result = await requestCard({ id: eventId, name: eventName, date: eventDate },
          { id: guestId, fullName, identifier, department }, "view");
        if (current) setCard(result);
      } catch (issue) {
        if (current) setError(issue.message || "Couldn’t load the guest QR.");
      } finally {
        if (current) setBusy(false);
      }
    }
    queueMicrotask(() => { if (current) void load(); });
    return () => { current = false; };
  }, [eventId, eventName, eventDate, guestId, fullName, identifier, department, loadVersion]);

  async function save(action) {
    setBusy(true);
    setError("");
    setNotice("");
    try {
      setCard(await requestCard(event, guest, action, action === "replace" ? card.cardId : undefined));
      setNotice("New QR generated.");
    } catch (issue) {
      // A lost response can still mean the replacement committed. Reload before offering a download.
      setCard(null);
      setError(issue.message || "Couldn’t save the guest QR.");
    } finally {
      setConfirming(false);
      setBusy(false);
    }
  }

  const filename = guest.identifier.replace(/[^a-z0-9_-]/gi, "-") || "guest";
  return (
    <Dialog titleId="guest-card-title" onClose={() => { if (!busy) close(); }}
      className="bottom-sheet admin-dialog guest-card-dialog">
      <h2 id="guest-card-title">Guest QR code</h2>
      <p className="screen-description">{guest.fullName} · {guest.identifier}</p>
      {busy && <p role="status">Loading guest QR…</p>}
      {notice && !busy && <p role="status">{notice}</p>}
      {error && <p className="field-error" role="alert">{error}</p>}
      {card && (
        <div className="guest-card-preview">
          <p>{card.cardType === "gold" ? "Gold · Manager" : "Blue · Staff"}</p>
          {card.expired
            ? <p className="field-error">This QR has expired. Regenerate it to issue a new card.</p>
            : <img src={card.image} width="324" height="204" alt={`Drink Pass card for ${guest.fullName}`} />}
        </div>
      )}
      {confirming ? (
        <>
          <p>The previous QR will stop working.</p>
          <p className="screen-description">The guest’s balance and order history will be preserved.</p>
          <div className="admin-form-actions">
            <button type="button" className="button button-secondary" disabled={busy} onClick={() => setConfirming(false)}>Cancel</button>
            <button type="button" className="button button-primary" disabled={busy} onClick={() => save("replace")}>Replace QR</button>
          </div>
        </>
      ) : (
        <div className="guest-card-actions">
          {card && !card.expired && !busy && (
            <a className="button button-primary" href={card.image} download={`drink-pass-card-${filename}.png`}>Download card</a>
          )}
          {card && <button type="button" className="button button-secondary" disabled={busy}
            onClick={() => { setNotice(""); setConfirming(true); }}>Regenerate QR</button>}
          {!card && !error && !busy && (
            <button type="button" className="button button-primary" onClick={() => save("issue")}>Generate QR</button>
          )}
          {error && <button type="button" className="button button-secondary" onClick={() => {
            setBusy(true);
            setError("");
            setLoadVersion((version) => version + 1);
          }}>Reload QR</button>}
          <button type="button" className="button button-secondary" disabled={busy} onClick={close}>Close</button>
        </div>
      )}
    </Dialog>
  );
}

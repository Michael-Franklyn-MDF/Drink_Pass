import { useEffect, useState } from "react";
import { manageGuestCard } from "./lib/liveEventStore.js";
import { Dialog } from "./ui.jsx";

async function requestCard(event, guest, action, expectedCard) {
  const card = await manageGuestCard(event, guest, action, expectedCard);
  if (!card) return null;
  const { default: QRCode } = await import("qrcode");
  return { ...card, image: await QRCode.toDataURL(card.qr, { width: 480 }) };
}

export default function GuestCardDialog({ event, guest, close }) {
  const [card, setCard] = useState(null);
  const [busy, setBusy] = useState(true);
  const [confirming, setConfirming] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [loadVersion, setLoadVersion] = useState(0);

  useEffect(() => {
    let current = true;
    async function load() {
      try {
        const result = await requestCard(event, guest.id, "view");
        if (current) setCard(result);
      } catch (issue) {
        if (current) setError(issue.message || "Couldn’t load the guest QR.");
      } finally {
        if (current) setBusy(false);
      }
    }
    queueMicrotask(() => { if (current) void load(); });
    return () => { current = false; };
  }, [event, guest.id, loadVersion]);

  async function save(action) {
    setBusy(true);
    setError("");
    setNotice("");
    try {
      setCard(await requestCard(event, guest.id, action, action === "replace" ? card.cardId : undefined));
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
            : <img src={card.image} width="220" height="220" alt={`QR code for ${guest.fullName}`} />}
        </div>
      )}
      {confirming ? (
        <>
          <p>The previous QR will stop working.</p>
          <p className="screen-description">The guest’s balance and order history will be preserved.</p>
          <div className="admin-form-actions">
            <button type="button" className="button button-primary" disabled={busy} onClick={() => save("replace")}>Replace QR</button>
            <button type="button" className="button button-secondary" disabled={busy} onClick={() => setConfirming(false)}>Cancel</button>
          </div>
        </>
      ) : (
        <div className="guest-card-actions">
          {card && !card.expired && !busy && (
            <a className="button button-primary" href={card.image} download={`drink-pass-${filename}.png`}>Download QR</a>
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

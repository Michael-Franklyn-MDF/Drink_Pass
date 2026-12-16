import { useState } from "react";
import { formatEventDate } from "./AdminEventSetup.jsx";
import { buildCardZip, exportFileName } from "./cardExport.js";
import { exportGuestCards } from "./lib/liveEventStore.js";
import { Dialog } from "./ui.jsx";

const SKIPPED_SHOWN = 8;

function saveFile(bytes, name) {
  const url = URL.createObjectURL(new Blob([bytes], { type: "application/zip" }));
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 60_000);
}

export default function BulkCardDialog({ event, guestCount, close }) {
  const [stage, setStage] = useState("confirm");
  const [progress, setProgress] = useState({ done: 0, total: guestCount });
  const [result, setResult] = useState(null);
  const [error, setError] = useState("");
  const working = stage === "working";

  async function start() {
    setStage("working");
    setError("");
    setProgress({ done: 0, total: guestCount });
    try {
      const data = await exportGuestCards(event.id);
      if (data.cards.length) {
        setProgress({ done: 0, total: data.cards.length });
        const zip = await buildCardZip(data, {
          event: { name: data.eventName, date: formatEventDate(event.date) },
          onProgress: (done, total) => setProgress({ done, total }),
        });
        saveFile(zip, exportFileName(data.eventName));
      }
      setResult(data);
      setStage("done");
    } catch (issue) {
      setError(issue.message || "Couldn’t prepare the cards. Try again.");
      setStage("confirm");
    }
  }

  const exported = result?.cards.length ?? 0;
  const issued = result?.cards.filter((card) => card.issued).length ?? 0;
  const skipped = result?.skipped ?? [];
  return (
    <Dialog titleId="bulk-card-title" onClose={() => { if (!working) close(); }} className="bottom-sheet admin-dialog bulk-card-dialog">
      <h2 id="bulk-card-title">Download all cards</h2>
      {stage === "confirm" && (
        <>
          <p className="screen-description">
            Creates a ZIP with a print-ready card (85.6 × 54 mm, blue for staff, gold for managers) for each of
            the {guestCount} {guestCount === 1 ? "guest" : "guests"} in {event.name}, plus <strong>cards.csv</strong>.
          </p>
          <p className="screen-description">Guests without a QR get one now. Existing QR codes don’t change.</p>
          <p className="bulk-card-warning">Every card works as a drink pass. Keep the file private and delete it after printing.</p>
          {error && <p className="field-error" role="alert">{error}</p>}
          <div className="admin-form-actions">
            <button type="button" className="button button-secondary" onClick={close}>Cancel</button>
            <button type="button" className="button button-primary" onClick={start}>Download ZIP</button>
          </div>
        </>
      )}
      {working && (
        <div className="bulk-card-progress" role="status">
          <p>{progress.done ? `Creating cards… ${progress.done} of ${progress.total}` : "Fetching signed QR codes…"}</p>
          <progress max={progress.total || 1} value={progress.done} aria-label="Card export progress" />
          <p className="screen-description">Keep this window open. Large events take about a minute.</p>
        </div>
      )}
      {stage === "done" && (
        <>
          <p role="status">
            {exported ? `Downloaded ${exported} ${exported === 1 ? "card" : "cards"}.` : "No cards could be downloaded."}
            {issued > 0 && ` ${issued} new ${issued === 1 ? "QR was" : "QRs were"} issued for guests who had none.`}
          </p>
          {skipped.length > 0 && (
            <div className="bulk-card-skipped">
              <p className="field-error">
                {skipped.length} {skipped.length === 1 ? "guest was" : "guests were"} skipped
                {exported ? " (listed in skipped-guests.csv)" : ""}:
              </p>
              <ul>
                {skipped.slice(0, SKIPPED_SHOWN).map(({ staffId, fullName, reason }) => (
                  <li key={`${staffId}-${fullName}`}>{fullName} · {staffId || "no Staff ID"} · {reason}</li>
                ))}
              </ul>
              {skipped.length > SKIPPED_SHOWN && <p className="screen-description">…and {skipped.length - SKIPPED_SHOWN} more.</p>}
            </div>
          )}
          <div className="admin-form-actions">
            <button type="button" className="button button-primary" onClick={close}>Close</button>
          </div>
        </>
      )}
    </Dialog>
  );
}

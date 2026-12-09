import { useEffect, useState } from "react";

// Shown while Admin's code downloads and while the live event first loads.
// It reuses Admin's own layout classes so the real page fills in without
// anything moving.
const SHOW_AFTER_MS = 200;
const SLOW_AFTER_MS = 8000;
const NAV = [["overview", "Overview"], ["guests", "Guests"], ["orders", "Orders"]];

// Several skeletons can follow one another during a single load (code, then
// sign-in check, then data). They share one clock so the load reads as one
// continuous screen: no second delay, and the slow notice keeps its timing.
let startedAt = 0;
let shown = false;
let endedAt = 0;

function begin() {
  const now = Date.now();
  if (!startedAt || now - endedAt > 1000) {
    startedAt = now;
    shown = false;
  }
}

export default function AdminSkeleton({ onRetry = () => window.location.reload() }) {
  useState(begin);
  const [visible, setVisible] = useState(shown);
  const [slow, setSlow] = useState(false);

  useEffect(() => {
    const elapsed = Date.now() - startedAt;
    const showTimer = window.setTimeout(() => {
      shown = true;
      setVisible(true);
    }, Math.max(0, SHOW_AFTER_MS - elapsed));
    const slowTimer = window.setTimeout(() => setSlow(true), Math.max(0, SLOW_AFTER_MS - elapsed));
    return () => {
      window.clearTimeout(showTimer);
      window.clearTimeout(slowTimer);
      endedAt = Date.now();
    };
  }, []);

  function retry() {
    startedAt = Date.now();
    shown = true;
    setSlow(false);
    onRetry();
  }

  // Fixed labels are real text; values that come from the event are soft bars
  // sized by sample text, so every block is as tall as the real one.
  const bar = (sample, dark = false) => <span className={`skeleton-text${dark ? " skeleton-dark" : ""}`}>{sample}</span>;

  return (
    <section className={`admin-screen admin-skeleton${visible ? "" : " admin-skeleton-hidden"}`}
      aria-label="Admin workspace" aria-busy="true">
      <header className="admin-topbar">
        <div className="admin-topbar-inner">
          <span className="admin-brand">
            <span className="admin-brand-mark">
              <img src="/assets/brand/mark.svg" alt="Drink Pass" width="26" height="26" />
            </span>
            <span className="admin-brand-name" aria-hidden="true">Drink Pass</span>
          </span>
          <nav className="admin-tabs" aria-hidden="true">
            {NAV.map(([id, label]) => <span key={id} className="skeleton-nav">{label}</span>)}
          </nav>
          <div className="admin-topbar-end" aria-hidden="true">
            <span className="event-switch">{bar("Year-End Staff Party")}<span className="event-switch-chevron" /></span>
          </div>
        </div>
      </header>
      <div className="admin-workspace">
        <div className="admin-content">
          <p className="visually-hidden" role="status">{slow ? "Still connecting to Drink Pass." : "Loading Admin…"}</p>
          {slow && (
            <div className="skeleton-slow" role="alert">
              <span>Still connecting to Drink Pass…</span>
              <button className="button button-secondary" type="button" onClick={retry}>Try again</button>
            </div>
          )}
          <div aria-hidden="true">
            <div className="admin-page-header"><p className="screen-title">Overview</p></div>
            <div className="overview">
              <div className="bento-hero">
                <p className="bento-live">{bar("Live · updates as drinks are confirmed", true)}</p>
                <p className="bento-hero-value">{bar("128", true)}</p>
                <p className="bento-hero-label">drinks served</p>
                <span className="bento-split" />
                <div className="bento-split-legend">{bar("Staff 000", true)}{bar("Managers 00", true)}</div>
              </div>
              {["Guests served", "Last drink", "Staff drinks left", "By bartender"].map((label) => (
                <div key={label} className="overview-tile">
                  <p className="skeleton-label">{label}</p>
                  <p className="overview-value">{bar("64 / 80")}</p>
                  <div className="overview-detail">{bar("80% have had a drink")}</div>
                </div>
              ))}
              {["Drinks per hour", "Latest drinks"].map((label) => (
                <div key={label} className="overview-panel overview-wide">
                  <p className="skeleton-label">{label}</p>
                  <span className="skeleton-block" style={{ height: 150, marginTop: 16 }} />
                </div>
              ))}
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}

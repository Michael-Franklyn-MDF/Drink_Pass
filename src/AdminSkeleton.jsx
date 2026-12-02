import { useEffect, useState } from "react";
import { readCollapsed } from "./adminSidebar.js";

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
  const [state] = useState(() => {
    begin();
    return { collapsed: readCollapsed() };
  });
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

  // Fixed labels are real text; values that come from the event are grey bars
  // sized by sample text, so every row is exactly as tall as the real one.
  const bar = (sample, dark = false) => <span className={`skeleton-text${dark ? " skeleton-dark" : ""}`}>{sample}</span>;
  const tiles = [
    ["Drinks served", "128", "Staff 00  Managers 00"],
    ["Guests served", "64 / 80", "80% have had a drink"],
    ["Staff drinks left", "240 / 400", "3 used every drink"],
    ["Last drink", "2 min ago", "9:41 PM · Bar 1"],
  ];

  return (
    <section className={`admin-screen admin-skeleton${state.collapsed ? " admin-collapsed" : ""}${visible ? "" : " admin-skeleton-hidden"}`}
      aria-label="Admin workspace" aria-busy="true">
      <aside className="admin-sidebar">
        <div className="admin-sidebar-top">
          <div className="admin-brand">
            <img className="admin-brand-mark" src="/assets/brand/mark.svg" alt="Drink Pass" width="32" height="32" />
            <span className="admin-brand-text">
              <img src="/assets/brand/lockup-horizontal.svg" alt="Drink Pass" height="28" />
              <span>Admin workspace</span>
            </span>
          </div>
          <span className="admin-sidebar-toggle" aria-hidden="true" />
        </div>
        {!state.collapsed && (
          <div className="event-picker" aria-hidden="true">
            <span className="event-picker-label">Event</span>
            <span className="skeleton-block skeleton-dark" style={{ height: 38 }} />
            <p className="event-picker-date">{bar("27 Nov 2026", true)}</p>
            <span className="event-picker-new">+ New event</span>
          </div>
        )}
        <nav aria-hidden="true">
          {NAV.map(([id, label]) => (
            <span key={id} className="skeleton-nav">
              <img src={`/assets/${id}.svg`} alt="" />
              <span className="admin-nav-label">{label}</span>
            </span>
          ))}
        </nav>
        <div className="admin-account" aria-hidden="true">
          {!state.collapsed && <span className="admin-account-email">{bar("someone@example.com", true)}</span>}
          <span className="skeleton-block skeleton-dark" style={{ height: 40 }} />
        </div>
      </aside>
      <div className="admin-workspace">
        <header className="admin-workspace-bar" aria-hidden="true">{bar("Event name here")} / <strong>Overview</strong></header>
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
              <p className="overview-status">{bar("Live · updates automatically as drinks are confirmed")}</p>
              <div className="overview-tiles">
                {tiles.map(([label, value, detail]) => (
                  <div key={label} className="overview-tile">
                    <p className="skeleton-label">{label}</p>
                    <p className="overview-value">{bar(value)}</p>
                    <div className="overview-detail">{bar(detail)}</div>
                  </div>
                ))}
              </div>
              <div className="overview-charts">
                {["Drinks per hour", "Drinks by bartender"].map((label) => (
                  <div key={label} className="overview-panel">
                    <p className="skeleton-label">{label}</p>
                    <span className="skeleton-block" style={{ height: 150, marginTop: 16 }} />
                  </div>
                ))}
              </div>
              <div className="overview-panel">
                <p className="skeleton-label">Latest drinks</p>
                {[0, 1, 2, 3].map((row) => (
                  <span key={row} className="skeleton-block" style={{ height: 14, marginTop: 18 }} />
                ))}
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}

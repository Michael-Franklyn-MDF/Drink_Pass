import { useEffect, useState } from "react";
import { backendMode, formatTime } from "./eventStore.js";
import { formatEventDate } from "./AdminEventSetup.jsx";
import { overviewStats, timeAgo } from "./overviewStats.js";

// Admin already re-fetches live data every few seconds (LiveEventGate), so the
// overview only needs to keep "x min ago" current.
const CLOCK_MS = 15_000;
const number = new Intl.NumberFormat("en");
// Six rows keep the latest-drinks card level with the hourly chart beside it.
const LATEST_ROWS = 6;

const hourFormat = new Intl.DateTimeFormat(undefined, { hour: "numeric", minute: "2-digit" });
const twelveHour = hourFormat.formatToParts(new Date(2000, 0, 1, 19)).some((part) => part.type === "dayPeriod");

// "7 PM" on a 12-hour clock, "19:00" on a 24-hour one, so the axis never shows a bare "19".
function hourLabel(hour) {
  const label = hourFormat.format(new Date(2000, 0, 1, hour));
  return twelveHour ? label.replace(/[:.]00/, "") : label;
}

export function initials(name = "") {
  return name.trim().split(/\s+/).slice(0, 2).map((word) => word[0]?.toUpperCase() ?? "").join("") || "?";
}

function StatTile({ label, value, className = "", children }) {
  return (
    <section className={`overview-tile ${className}`} aria-label={label}>
      <h2>{label}</h2>
      <p className="overview-value">{value}</p>
      {children && <div className="overview-detail">{children}</div>}
    </section>
  );
}

function HourChart({ day, hours }) {
  const max = Math.max(1, ...hours.map((item) => item.drinks));
  const peak = hours.find((item) => item.drinks === max)?.hour;
  // Every column carries its value while they fit; past that, only the busiest hour.
  const labelAll = hours.length <= 12;
  return (
    <section className="overview-panel overview-wide" aria-labelledby="overview-hours">
      <div className="overview-panel-header">
        <h2 id="overview-hours" className="overview-panel-title">Drinks per hour</h2>
        {day && <p className="overview-panel-note">{formatEventDate(day)}</p>}
      </div>
      {hours.length ? (
        <>
          <div className="hour-chart" aria-hidden="true">
            {hours.map(({ hour, drinks }, index) => (
              <div className="hour-column" key={hour}>
                <span className="hour-bar-slot">
                  {drinks > 0 && (
                    <span className={`hour-bar${hour === peak ? " is-peak" : ""}`} style={{ height: `${(drinks / max) * 100}%` }}>
                      {(labelAll || hour === peak) && <span className="hour-value">{drinks}</span>}
                      <span className="chart-tooltip">{hourLabel(hour)} · {drinks} {drinks === 1 ? "drink" : "drinks"}</span>
                    </span>
                  )}
                </span>
                <span className="hour-label">{hours.length <= 12 || index % 2 === 0 ? hourLabel(hour) : ""}</span>
              </div>
            ))}
          </div>
          <table className="visually-hidden">
            <caption>Drinks per hour</caption>
            <thead><tr><th scope="col">Hour</th><th scope="col">Drinks</th></tr></thead>
            <tbody>{hours.map(({ hour, drinks }) => (
              <tr key={hour}><th scope="row">{hourLabel(hour)}</th><td>{drinks}</td></tr>
            ))}</tbody>
          </table>
        </>
      ) : <p className="overview-empty">No drinks served yet.</p>}
    </section>
  );
}

function BartenderChart({ rows }) {
  const max = Math.max(1, ...rows.map((row) => row.drinks));
  return (
    <section className="overview-panel" aria-labelledby="overview-bartenders">
      <h2 id="overview-bartenders">By bartender</h2>
      {rows.length ? (
        <ul className="bar-list">
          {rows.map(({ name, drinks }) => (
            <li key={name}>
              <span className="bar-list-name">{name}</span>
              <span className="bar-list-track" aria-hidden="true">
                <span className="bar-list-bar" style={{ width: `${(drinks / max) * 100}%` }} />
              </span>
              <span className="bar-list-value">{number.format(drinks)}</span>
            </li>
          ))}
        </ul>
      ) : <p className="overview-empty">No drinks served yet.</p>}
    </section>
  );
}

export default function Overview({ guests, orders, onShowOrders }) {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), CLOCK_MS);
    return () => clearInterval(timer);
  }, []);
  const stats = overviewStats(guests, orders);
  const last = stats.lastDrink;
  const { drinks, staffDrinks } = stats;
  const staffShare = drinks.total ? (drinks.staff / drinks.total) * 100 : 0;
  const leftShare = staffDrinks.allowance ? (staffDrinks.left / staffDrinks.allowance) * 100 : 0;

  return (
    <div className="overview">
      <section className="bento-hero" aria-label="Drinks served">
        <p className="bento-live">
          <span className="live-dot" aria-hidden="true" />
          {backendMode ? "Live · updates as drinks are confirmed" : "Sample figures stored in this browser"}
        </p>
        <p className="bento-hero-value">{number.format(drinks.total)}</p>
        <p className="bento-hero-label">{drinks.total === 1 ? "drink" : "drinks"} served</p>
        {/* A staff/managers split, not progress: the legend swatches say which is which. */}
        <div className="bento-split" aria-hidden="true"><span style={{ width: `${staffShare}%` }} /></div>
        <div className="bento-split-legend">
          <span><span className="legend-swatch is-staff" aria-hidden="true" />Staff {number.format(drinks.staff)}</span>
          <span><span className="legend-swatch is-managers" aria-hidden="true" />Managers {number.format(drinks.managers)}</span>
        </div>
      </section>

      <section className="overview-tile overview-ring-tile" aria-label="Guests served">
        <span className="overview-ring" style={{ "--share": stats.guests.share }} aria-hidden="true">
          <span>{stats.guests.share}%</span>
        </span>
        <div>
          <h2>Guests served</h2>
          <p className="overview-value">{number.format(stats.guests.served)} / {number.format(stats.guests.total)}</p>
          <p className="overview-detail">{(() => {
            const waiting = stats.guests.total - stats.guests.served;
            return waiting === 0 ? "Everyone has had a drink" : `${number.format(waiting)} still to be served`;
          })()}</p>
        </div>
      </section>

      <StatTile label="Last drink" className="overview-tile-butter" value={last ? timeAgo(last.scannedAt, now) : "None yet"}>
        {last && <span>{[last.drink, last.bartender, formatTime(last.scannedAt)].filter(Boolean).join(" · ")}</span>}
      </StatTile>

      <StatTile label="Staff drinks left"
        value={<>{number.format(staffDrinks.left)} <small>/ {number.format(staffDrinks.allowance)}</small></>}>
        <span className="overview-meter" aria-hidden="true"><span style={{ width: `${leftShare}%` }} /></span>
        <span>{staffDrinks.usedUp} {staffDrinks.usedUp === 1 ? "staff guest has" : "staff guests have"} used every drink</span>
      </StatTile>

      <BartenderChart rows={stats.byBartender} />

      <HourChart day={stats.perHour.day} hours={stats.perHour.hours} />

      <section className="overview-panel overview-wide" aria-labelledby="overview-latest">
        <div className="overview-panel-header">
          <h2 id="overview-latest" className="overview-panel-title">Latest drinks</h2>
          {orders.length > 0 && (
            <button type="button" className="button button-secondary button-small overview-see-all" onClick={onShowOrders}>See all</button>
          )}
        </div>
        {stats.latest.length ? (
          <table className="latest-table" aria-label="Latest drinks">
            <thead className="visually-hidden"><tr>{["Guest", "Staff ID", "Bartender", "Time"]
              .map((column) => <th key={column} scope="col">{column}</th>)}</tr></thead>
            <tbody>{stats.latest.slice(0, LATEST_ROWS).map((order) => (
              <tr key={order.id}>
                <th scope="row">
                  <span className="latest-guest">
                    <span className="guest-avatar guest-avatar-small" aria-hidden="true">{initials(order.guest?.fullName)}</span>
                    <span>
                      <strong>{order.guest?.fullName}</strong>
                      {order.drink && <span className="latest-drink"> · {order.drink}</span>}
                    </span>
                  </span>
                </th>
                <td className="latest-meta">{order.guest?.staffId ?? order.guest?.identifier ?? ""}</td>
                <td className="latest-meta">{order.bartender}</td>
                <td className="latest-meta">{formatTime(order.scannedAt)}</td>
              </tr>
            ))}</tbody>
          </table>
        ) : <p className="overview-empty">No drinks served yet. They appear here as bartenders confirm them.</p>}
      </section>
    </div>
  );
}

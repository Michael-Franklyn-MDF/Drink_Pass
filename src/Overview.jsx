import { useEffect, useState } from "react";
import { backendMode, formatTime } from "./eventStore.js";
import { formatEventDate } from "./AdminEventSetup.jsx";
import { overviewStats, timeAgo } from "./overviewStats.js";

// Admin already re-fetches live data every few seconds (LiveEventGate), so the
// overview only needs to keep "x min ago" current.
const CLOCK_MS = 15_000;
const number = new Intl.NumberFormat("en");

function hourLabel(hour) {
  return `${String(hour).padStart(2, "0")}:00`;
}

function StatTile({ label, value, children }) {
  return (
    <section className="overview-tile" aria-label={label}>
      <h2>{label}</h2>
      <p className="overview-value">{value}</p>
      {children && <div className="overview-detail">{children}</div>}
    </section>
  );
}

function HourChart({ day, hours }) {
  const max = Math.max(1, ...hours.map((item) => item.drinks));
  // Label only the busiest hour; the tooltip and table carry the rest.
  const peak = hours.find((item) => item.drinks === max)?.hour;
  return (
    <section className="overview-panel" aria-labelledby="overview-hours">
      <h2 id="overview-hours">Drinks per hour</h2>
      {day && <p className="overview-panel-note">{formatEventDate(day)}</p>}
      {hours.length ? (
        <>
          <div className="hour-chart" aria-hidden="true">
            {hours.map(({ hour, drinks }, index) => (
              <div className="hour-column" key={hour}>
                <span className="hour-bar-slot">
                  {drinks > 0 && (
                    <span className="hour-bar" style={{ height: `${(drinks / max) * 100}%` }}>
                      {hour === peak && <span className="hour-value">{drinks}</span>}
                      <span className="chart-tooltip">{hourLabel(hour)} · {drinks} {drinks === 1 ? "drink" : "drinks"}</span>
                    </span>
                  )}
                </span>
                <span className="hour-label">{hours.length <= 12 || index % 2 === 0 ? String(hour).padStart(2, "0") : ""}</span>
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
      <h2 id="overview-bartenders">Drinks by bartender</h2>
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

  return (
    <div className="overview">
      <p className="overview-status">
        {backendMode ? "Live · updates automatically as drinks are confirmed" : "Sample figures stored in this browser"}
      </p>

      <div className="overview-tiles">
        <StatTile label="Drinks served" value={number.format(stats.drinks.total)}>
          <span>Staff {number.format(stats.drinks.staff)}</span>
          <span>Managers {number.format(stats.drinks.managers)}</span>
        </StatTile>
        <StatTile label="Guests served" value={`${number.format(stats.guests.served)} / ${number.format(stats.guests.total)}`}>
          <span>{stats.guests.share}% of guests have had a drink</span>
        </StatTile>
        <StatTile label="Staff drinks left"
          value={`${number.format(stats.staffDrinks.left)} / ${number.format(stats.staffDrinks.allowance)}`}>
          <span>{stats.staffDrinks.usedUp} {stats.staffDrinks.usedUp === 1 ? "staff guest has" : "staff guests have"} used every drink</span>
        </StatTile>
        <StatTile label="Last drink" value={last ? timeAgo(last.scannedAt, now) : "None yet"}>
          {last && <span>{formatTime(last.scannedAt)} · {last.bartender}</span>}
        </StatTile>
      </div>

      <div className="overview-charts">
        <HourChart day={stats.perHour.day} hours={stats.perHour.hours} />
        <BartenderChart rows={stats.byBartender} />
      </div>

      <section className="overview-panel" aria-labelledby="overview-latest">
        <div className="overview-panel-header">
          <h2 id="overview-latest">Latest drinks</h2>
          {orders.length > 0 && (
            <button type="button" className="button button-secondary button-small" onClick={onShowOrders}>See all</button>
          )}
        </div>
        {stats.latest.length ? (
          <div className="admin-table-panel">
            <table aria-label="Latest drinks">
              <thead><tr>{["Time", "Guest name", "Staff ID", "Guest type", "Bartender"]
                .map((column) => <th key={column} scope="col">{column}</th>)}</tr></thead>
              <tbody>{stats.latest.map((order) => (
                <tr key={order.id}>
                  <td>{formatTime(order.scannedAt)}</td>
                  <th scope="row">{order.guest?.fullName}</th>
                  <td>{order.guest?.staffId ?? order.guest?.identifier ?? ""}</td>
                  <td>{order.guest?.role === "manager" ? "Manager" : "Staff"}</td>
                  <td>{order.bartender}</td>
                </tr>
              ))}</tbody>
            </table>
          </div>
        ) : <p className="overview-empty">No drinks served yet. They appear here as bartenders confirm them.</p>}
      </section>
    </div>
  );
}

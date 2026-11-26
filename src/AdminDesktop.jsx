import { useState } from "react";
import { EventPicker } from "./AdminEventSetup.jsx";
import { backendMode, formatTime, localDate } from "./eventStore.js";
import "./admin-desktop.css";

const SECTIONS = {
  overview: ["Overview", "Admin dashboard", "Monitor registration, drink redemptions, and bar stock."],
  guests: ["Guest list", "Guest list", "Review the approved roster and track guest registration."],
  stock: ["Drinks & stock", "Drinks & stock", "Monitor availability and update stock at the bar."],
  orders: ["Served drinks", "Served drinks", "Review successful voucher redemptions and export records for reconciliation."],
};
const LOW_STOCK = 10;
const PAGE_SIZE = 7;
const number = new Intl.NumberFormat("en-KE");

function Button({ children, primary, ...props }) {
  return <button className={`desktop-button${primary ? " desktop-button-primary" : ""}`} type="button" {...props}>{children}</button>;
}

function Filter({ label, value, onChange, children }) {
  return (
    <select className="desktop-control" aria-label={label} value={value} onChange={(event) => onChange(event.target.value)}>
      {children}
    </select>
  );
}

function DateFilter({ filters }) {
  return (
    <Filter label="Filter by date" value={filters.date} onChange={filters.setDate}>
      <option value="today">Today</option>
      <option value="all">All dates</option>
      {filters.dates.filter((day) => day !== filters.today).map((day) => <option key={day} value={day}>{day}</option>)}
    </Filter>
  );
}

function Search({ label, value, onChange }) {
  return <input className="desktop-control desktop-search" type="search" aria-label={label} placeholder={label}
    value={value} onChange={(event) => onChange(event.target.value)} />;
}

function Metrics({ items }) {
  return (
    <dl className="desktop-metrics">
      {items.map(([label, value, description]) => (
        <div className="desktop-card desktop-metric" key={label}>
          <dt>{label}</dt>
          <dd className="desktop-metric-value">{number.format(value)}</dd>
          <dd className="desktop-muted">{description}</dd>
        </div>
      ))}
    </dl>
  );
}

function Badge({ tone, children }) {
  return <span className={`desktop-badge${tone ? ` desktop-badge-${tone}` : ""}`}>{children}</span>;
}

function DataTable({ label, columns, rows, empty, paginate = false }) {
  const [page, setPage] = useState(0);
  const lastPage = Math.max(0, Math.ceil(rows.length / PAGE_SIZE) - 1);
  const current = Math.min(page, lastPage);
  const start = paginate ? current * PAGE_SIZE : 0;
  const visible = paginate ? rows.slice(start, start + PAGE_SIZE) : rows;

  return (
    <>
      <div className="desktop-table-scroll">
        <table className="desktop-table" aria-label={label}>
          <thead><tr>{columns.map((column) => <th scope="col" key={column}>{column}</th>)}</tr></thead>
          <tbody>
            {visible.map(({ id, cells }) => (
              <tr key={id}>{cells.map((cell, index) => <td key={columns[index]}>{cell}</td>)}</tr>
            ))}
            {visible.length === 0 && <tr><td className="desktop-empty" colSpan={columns.length}>{empty}</td></tr>}
          </tbody>
        </table>
      </div>
      {paginate && rows.length > 0 && (
        <div className="desktop-pagination">
          <span>Showing {number.format(start + 1)}–{number.format(start + visible.length)} of {number.format(rows.length)}</span>
          {lastPage > 0 && (
            <div className="desktop-actions">
              <Button aria-label="Previous page" disabled={current === 0} onClick={() => setPage(current - 1)}>‹</Button>
              <Button aria-label="Next page" disabled={current === lastPage} onClick={() => setPage(current + 1)}>›</Button>
            </div>
          )}
        </div>
      )}
    </>
  );
}

function stockStatus(drink) {
  if (!drink.stock) return ["Out of stock", "low"];
  if (drink.paused) return ["Paused"];
  if (drink.stock <= LOW_STOCK) return ["Low stock", "low"];
  return ["In stock"];
}

function HourlyChart({ orders }) {
  const counts = Array(24).fill(0);
  for (const order of orders) counts[new Date(order.scannedAt).getHours()] += 1;
  const peak = Math.max(...counts);
  const peakHour = counts.indexOf(peak);
  const first = counts.findIndex(Boolean);
  const last = counts.findLastIndex(Boolean);
  const start = Math.max(0, Math.min(first, 16));
  const end = Math.min(24, Math.max(last + 1, start + 8));
  const limit = Math.max(4, Math.ceil(peak / 4) * 4);
  const hourLabel = (hour) => `${String(hour).padStart(2, "0")}:00`;

  return (
    <section className="desktop-card">
      <div className="desktop-card-header">
        <div><h2>Drinks served by hour</h2><p className="desktop-muted">Redeemed vouchers · Local time</p></div>
        {peak > 0 && <Badge tone="green">Peak {hourLabel(peakHour)} · {number.format(peak)}</Badge>}
      </div>
      {peak === 0 ? <p className="desktop-empty">No drinks served for this period.</p> : (
        <div className="desktop-chart">
          <div className="desktop-chart-axis" aria-hidden="true">
            {[4, 3, 2, 1, 0].map((step) => <span key={step}>{number.format(limit * step / 4)}</span>)}
          </div>
          <ul className="desktop-chart-bars" aria-label="Number of drinks served by local hour">
            {counts.slice(start, end).map((count, index) => {
              const hour = start + index;
              const label = hourLabel(hour);
              return (
                <li key={hour} title={`${label}: ${count} served`} aria-label={`${label}, ${count} served`}>
                  <div className="desktop-chart-track">
                    <span className={hour === peakHour ? "desktop-peak-bar" : ""} style={{ height: `${count / limit * 100}%` }} />
                  </div>
                  <span className="desktop-chart-label" aria-hidden="true">{(end - start <= 12 || index % 2 === 0) && label}</span>
                </li>
              );
            })}
          </ul>
        </div>
      )}
    </section>
  );
}

function Overview({ data, registeredCount, periodOrders, onSelect }) {
  const low = data.drinks.filter((drink) => drink.stock <= LOW_STOCK);
  const stockWatch = [...data.drinks].sort((first, second) => first.stock - second.stock);
  return (
    <>
      <Metrics items={[
        ["Approved guests", data.guests.length, "On the guest list"],
        ["Registered guests", registeredCount, "Completed app registration"],
        ["Drinks served", periodOrders.length, "Vouchers redeemed in this period"],
        ["Low-stock drinks", low.length, `At or below ${LOW_STOCK} bottles`],
      ]} />
      <div className="desktop-overview-grid">
        <HourlyChart orders={periodOrders} />
        <section className="desktop-card">
          <div className="desktop-card-header"><h2>Stock watch</h2><Badge tone={low.length ? "low" : "green"}>{number.format(low.length)} low</Badge></div>
          {stockWatch.length === 0 && <p className="desktop-empty">No drinks have been added.</p>}
          <ul className="desktop-stock-watch">
            {stockWatch.slice(0, 4).map((drink) => (
              <li key={drink.id}>
                <strong>{drink.name}</strong>
                <span className="desktop-muted">{number.format(drink.stock)} left</span>
                {drink.stock <= LOW_STOCK && <Badge tone="low">Low</Badge>}
              </li>
            ))}
          </ul>
          <button className="desktop-link" type="button" onClick={() => onSelect("stock")}>Manage stock <span aria-hidden="true">→</span></button>
        </section>
      </div>
      <section className="desktop-card">
        <div className="desktop-card-header">
          <div><h2>Latest voucher activity</h2><p className="desktop-muted">Successful redemptions from the bar</p></div>
          <button className="desktop-link" type="button" onClick={() => onSelect("orders")}>View served drinks <span aria-hidden="true">→</span></button>
        </div>
        <DataTable label="Latest voucher activity" columns={["Time", "Guest", "Drink", "Bartender", "Status"]}
          empty="No drinks served for this period." rows={periodOrders.slice(0, 4).map((order) => ({
            id: order.id,
            cells: [formatTime(order.scannedAt), <strong>{order.guest.fullName}</strong>, order.drink, order.bartender,
              <Badge tone="green">Served</Badge>],
          }))} />
      </section>
    </>
  );
}

function Guests({ data, guests, guestSearch, registered, registeredCount, copyInvite }) {
  const [role, setRole] = useState("all");
  const [status, setStatus] = useState("all");
  const [query, setQuery] = guestSearch;
  const visible = guests.filter((guest) =>
    (role === "all" || guest.role === role) && (status === "all" || registered(guest) === (status === "registered")),
  );
  const rows = visible.map((guest) => {
    const isRegistered = registered(guest);
    const canCopy = backendMode && guest.invite;
    return {
      id: guest.id,
      cells: [
        <strong>{guest.fullName}</strong>,
        guest.department,
        guest.role === "manager" ? "Manager" : "Staff",
        <Badge tone={isRegistered ? "green" : undefined}>{isRegistered ? "Registered" : "Pending"}</Badge>,
        guest.remaining ?? "Unlimited",
        canCopy ? <button className="desktop-link" type="button" aria-label={`Copy invitation for ${guest.fullName}`}
          onClick={() => copyInvite(guest)}>Copy invitation</button> : "—",
      ],
    };
  });

  return (
    <>
      <Metrics items={[
        ["Approved guests", data.guests.length, "On the guest list"],
        ["Registered", registeredCount, "Completed app registration"],
        ["Pending registration", data.guests.length - registeredCount, "Invitations yet to be claimed"],
      ]} />
      <section className="desktop-card">
        <div className="desktop-toolbar">
          <Search label="Search guests" value={query} onChange={setQuery} />
          <Filter label="Filter by guest role" value={role} onChange={setRole}>
            <option value="all">All roles</option><option value="staff">Staff</option><option value="manager">Managers</option>
          </Filter>
          <Filter label="Filter by registration status" value={status} onChange={setStatus}>
            <option value="all">All registration statuses</option><option value="registered">Registered</option><option value="pending">Pending</option>
          </Filter>
        </div>
        <DataTable key={JSON.stringify([query, role, status])} label="Guest list" paginate
          columns={["Guest name", "Department", "Role", "Registration", "Vouchers left", "Invitation"]}
          rows={rows} empty={data.guests.length ? "No guests match these filters." : "Import a guest list or add a guest to get started."} />
      </section>
    </>
  );
}

function Stock({ drinks, openPanel }) {
  const [query, setQuery] = useState("");
  const [status, setStatus] = useState("all");
  const rows = drinks
    .filter((drink) => drink.name.toLowerCase().includes(query.trim().toLowerCase()))
    .map((drink) => ({ drink, availability: stockStatus(drink) }))
    .filter(({ availability: [label] }) => status === "all" || label === status)
    .map(({ drink, availability: [label, tone] }) => ({
      id: drink.id,
      cells: [
        <strong>{drink.name}</strong>, number.format(drink.stock), LOW_STOCK, <Badge tone={tone}>{label}</Badge>,
        <button className="desktop-link" type="button" aria-label={`Update stock for ${drink.name}`}
          onClick={() => openPanel("edit-stock", drink)}>Update stock</button>,
      ],
    }));

  return (
    <>
      <Metrics items={[
        ["Drinks tracked", drinks.length, "On the event menu"],
        ["Bottles remaining", drinks.reduce((sum, drink) => sum + drink.stock, 0), "Across all listed drinks"],
        ["Low-stock drinks", drinks.filter((drink) => drink.stock <= LOW_STOCK).length, `At or below ${LOW_STOCK} bottles`],
      ]} />
      <section className="desktop-card">
        <div className="desktop-toolbar">
          <Search label="Search drinks" value={query} onChange={setQuery} />
          <Filter label="Filter by stock status" value={status} onChange={setStatus}>
            <option value="all">All stock statuses</option>
            {["In stock", "Low stock", "Out of stock", "Paused"].map((option) => <option key={option}>{option}</option>)}
          </Filter>
        </div>
        <DataTable label="Drinks and stock" columns={["Drink", "Bottles remaining", "Low-stock threshold", "Status", "Action"]}
          rows={rows} empty={drinks.length ? "No drinks match these filters." : "Add a drink to set its starting stock."} />
      </section>
    </>
  );
}

function Orders({ orders, filters, drinks }) {
  return (
    <>
      <Metrics items={[["Drinks served", orders.length, "Successful redemptions matching these filters"]]} />
      <section className="desktop-card">
        <div className="desktop-toolbar">
          <DateFilter filters={filters} />
          <Filter label="Filter by bartender" value={filters.bartender} onChange={filters.setBartender}>
            <option value="all">All bartenders</option>
            {filters.bartenders.map((name) => <option key={name}>{name}</option>)}
          </Filter>
          <Filter label="Filter by served drink" value={filters.orderDrink} onChange={filters.setOrderDrink}>
            <option value="">All drinks</option>
            {drinks.map((name) => <option key={name}>{name}</option>)}
          </Filter>
          <Search label="Search served guests" value={filters.orderQuery} onChange={filters.setOrderQuery} />
        </div>
        <DataTable key={JSON.stringify([filters.date, filters.bartender, filters.orderDrink, filters.orderQuery])}
          label="Served drinks" columns={["Time", "Guest name", "Drink", "Bartender"]}
          paginate empty="No served drinks match these filters." rows={orders.map((order) => ({
            id: order.id,
            cells: [<><span>{formatTime(order.scannedAt)}</span><small className="desktop-order-date">{localDate(order.scannedAt)}</small></>,
              <strong>{order.guest.fullName}</strong>, order.drink, order.bartender],
          }))} />
      </section>
    </>
  );
}

export default function AdminDesktop({
  data, section, onSelect, openPanel, guests, guestSearch, copyInvite,
  periodOrders, orders, orderFilters, exportSpreadsheet, notice, error, signOut,
}) {
  const [sectionLabel, title, description] = SECTIONS[section];
  const eventName = data.event?.name ?? "Demo event";
  const demoRegistrations = new Set(Object.values(data.sessions));
  const registered = (guest) => backendMode ? !guest.invite : demoRegistrations.has(guest.id);
  const registeredCount = data.guests.filter(registered).length;
  const servedDrinkNames = [...new Set(data.orders.map((order) => order.drink))].sort();

  return (
    <div className="admin-desktop">
      <aside className="desktop-sidebar">
        <div className="desktop-brand">
          <img src="/assets/brand-staff.svg" alt="" width="28" height="28" />
          <div><strong>Drink Pass</strong><p>Admin workspace</p></div>
        </div>
        <nav className="desktop-nav" aria-label="Admin sections">
          {Object.entries(SECTIONS).map(([id, [label]]) => (
            <button type="button" key={id} aria-current={id === section ? "page" : undefined} onClick={() => onSelect(id)}>
              {id === "overview" ? <span className="desktop-overview-icon" aria-hidden="true" /> :
                <img src={`/assets/${id}.svg`} alt="" />}
              {label}
            </button>
          ))}
        </nav>
        <div className="desktop-current-event">
          <span>Current event</span><strong>{eventName}</strong>
          {data.event && <p>{data.event.date}</p>}
        </div>
      </aside>
      <div className="desktop-workspace">
        <header className="desktop-topbar">
          <div className="desktop-breadcrumb"><span>{eventName}</span><span aria-hidden="true">/</span><strong>{sectionLabel}</strong></div>
          {data.event && <EventPicker event={data.event} events={data.events} onCreate={() => openPanel("event")} />}
          {signOut ? (
            <details className="desktop-account"><summary aria-label="Admin account">AD</summary>
              <Button onClick={signOut}>Sign out</Button>
            </details>
          ) : <span className="desktop-avatar" aria-label="Admin">AD</span>}
        </header>
        <section className="desktop-content" aria-labelledby="desktop-admin-title">
          <header className="desktop-page-header">
            <div><h1 id="desktop-admin-title">{title}</h1><p>{description}</p></div>
            <div className="desktop-actions">
              {section === "overview" && <>
                <DateFilter filters={orderFilters} />
                <Button primary onClick={() => exportSpreadsheet(periodOrders)}>Export report</Button>
              </>}
              {section === "guests" && <>
                <Button onClick={() => openPanel("add-guest")}>Add guest</Button>
                <Button primary onClick={() => openPanel("import")}>Import guest list</Button>
              </>}
              {section === "stock" && <Button primary onClick={() => openPanel("add-stock")}>Add drink</Button>}
              {section === "orders" && <>
                <Button onClick={() => window.print()}>Export PDF</Button>
                <Button primary onClick={() => exportSpreadsheet()}>Export spreadsheet</Button>
              </>}
            </div>
          </header>
          {notice && <p className="desktop-feedback" role="status">{notice}</p>}
          {error && <p className="desktop-feedback desktop-feedback-error" role="alert">{error}</p>}
          {section === "overview" && <Overview data={data} registeredCount={registeredCount} periodOrders={periodOrders} onSelect={onSelect} />}
          {section === "guests" && <Guests data={data} guests={guests} guestSearch={guestSearch} registered={registered}
            registeredCount={registeredCount} copyInvite={copyInvite} />}
          {section === "stock" && <Stock drinks={data.drinks} openPanel={openPanel} />}
          {section === "orders" && <Orders orders={orders} filters={orderFilters} drinks={servedDrinkNames} />}
        </section>
      </div>
    </div>
  );
}

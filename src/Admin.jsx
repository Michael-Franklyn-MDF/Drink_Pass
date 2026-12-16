import { useState } from "react";
import {
  addGuests, backendMode, formatTime, IDENTIFIER_TYPES, INITIAL_VOUCHERS, localDate, useEvent,
} from "./eventStore.js";
import { EventButton, EventDialog, EventSwitcher, formatEventDate } from "./AdminEventSetup.jsx";
import { cardReport, cardReportSheets, COUNT_COLUMNS, DETAIL_COLUMNS } from "./cardReport.js";
import BulkCardDialog from "./BulkCardDialog.jsx";
import GuestCardDialog from "./GuestCardDialog.jsx";
import Overview, { initials } from "./Overview.jsx";
import { useSession } from "./session.js";
import { Dialog, ScreenTitle, TextField } from "./ui.jsx";

const TABS = { overview: ["Overview", "Overview"], guests: ["Guest list", "Guests"], orders: ["Served drinks", "Orders"] };
const NAV_TABS = Object.entries(TABS).map(([id, [, label]]) => ({ id, label }));
const IMPORT_COLUMNS = ["Full name", "Identifier", "Department", "Guest type", "Identifier type", "Drink allowance"];
const LEGACY_COLUMNS = { "guest type": "role", "drink allowance": "vouchers" };
const ORDER_COLUMNS = ["Drink", "Guest", "Date", "Time", "Bartender"];
const DATE_COLUMN = DETAIL_COLUMNS.indexOf("Date");

function ChoiceField({ label, name, options, ...props }) {
  return (
    <label className="admin-field">
      <span className="field-label">{label}</span>
      <select className="text-field" name={name} {...props}>
        {options.map(([value, title]) => <option key={value} value={value}>{title}</option>)}
      </select>
    </label>
  );
}

function guestProfile(values, defaultVouchers, cardEvent) {
  const fullName = String(values["Full name"] ?? "").trim();
  const identifier = String(values["Staff ID"] ?? values.Identifier ?? "").trim();
  const department = String(values.Department ?? "").trim();
  const role = String(values["Guest type"] ?? "staff").trim().toLowerCase() || "staff";
  const inputType = String(values["Identifier type"] ?? "").trim().toLowerCase() || "staff id";
  const identifierType = IDENTIFIER_TYPES.find((type) => type.toLowerCase() === inputType);
  const allowance = values["Drink allowance"];
  const remaining = role === "manager" || String(allowance ?? "").trim() === "" ? defaultVouchers : Number(allowance);
  if (!fullName || !identifier || !department || !identifierType || (cardEvent && identifierType !== "Staff ID") ||
      !["staff", "manager"].includes(role) || !Number.isInteger(remaining) || remaining < 0 || remaining > 2147483647) return null;
  return { fullName, identifier, department, role, identifierType, remaining };
}

async function readGuestRows(file) {
  if (/\.csv$/i.test(file.name)) {
    try {
      const { parse } = await import("csv-parse/browser/esm/sync");
      return parse(await file.text(), { bom: true, relax_column_count_less: true });
    } catch (issue) {
      if (Number.isInteger(issue.lines)) {
        throw new Error(`Check the CSV format near line ${issue.lines}.`);
      }
      throw new Error("Couldn’t read this CSV file.");
    }
  }
  if (!/\.xlsx$/i.test(file.name)) {
    throw new Error("Choose a CSV (.csv) or Excel (.xlsx) file.");
  }
  try {
    const { readSheet } = await import("read-excel-file/browser");
    return await readSheet(file, 1);
  } catch {
    throw new Error("Couldn’t read this Excel workbook.");
  }
}

async function readGuests(file, defaultVouchers, cardEvent) {
  const rows = await readGuestRows(file);
  if (!rows.length) throw new Error("The file contains no guests.");
  const [headings, ...body] = rows;
  const columns = headings?.map((value) => String(value ?? "").trim().toLowerCase()) ?? [];
  if (!columns.includes("full name") || !columns.includes("department") ||
      !(columns.includes("identifier") || columns.includes("staff id"))) {
    throw new Error(`Include Full name, ${cardEvent ? "Staff ID" : "Identifier"} and Department columns in the first row.`);
  }
  const profiles = [];
  for (const [index, row] of body.entries()) {
    if (row.every((value) => String(value ?? "").trim() === "")) continue;
    const values = Object.fromEntries(IMPORT_COLUMNS.map((key) => {
      const heading = key.toLowerCase();
      const column = columns.includes(heading) ? heading : LEGACY_COLUMNS[heading];
      return [key, row[columns.indexOf(column)]];
    }));
    values["Staff ID"] = row[columns.indexOf("staff id")];
    const profile = guestProfile(values, defaultVouchers, cardEvent);
    if (!profile) throw new Error(`Check guest details on row ${index + 2}.`);
    profiles.push(profile);
  }
  if (!profiles.length) throw new Error("The file contains no guests.");
  return profiles;
}

function Icon({ path }) {
  return (
    <svg className="admin-icon" viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor"
      strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d={path} />
    </svg>
  );
}

const ICONS = {
  signOut: "M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3M10 17l-5-5 5-5M5 12h11",
};

async function downloadWorkbook(data, name) {
  const { default: writeWorkbook } = await import("write-excel-file/browser");
  await writeWorkbook(data).toFile(name);
}

// Excel template with a Guest type dropdown and a self-filling Drink allowance.
async function downloadGuestTemplate(columns, defaultVouchers) {
  const [{ default: writeWorkbook }, { guestTemplateSheets, dataValidationFeature }] = await Promise.all([
    import("write-excel-file/browser"), import("./guestTemplate.js"),
  ]);
  await writeWorkbook(guestTemplateSheets(columns, defaultVouchers), { features: [dataValidationFeature] })
    .toFile("drink-pass-guest-template.xlsx");
}

function AdminDialog({ panel, close, notify, defaultVouchers, cardEvent }) {
  const isImport = panel.type === "import";
  const title = isImport ? "Import guests" : "Add guest";
  const templateColumns = cardEvent
    ? IMPORT_COLUMNS.filter((column) => column !== "Identifier type")
      .map((column) => column === "Identifier" ? "Staff ID" : column)
    : IMPORT_COLUMNS;
  const [error, setError] = useState("");
  const [saving, setSaving] = useState(false);
  const [guestType, setGuestType] = useState("staff");

  async function submit(event) {
    event.preventDefault();
    const values = Object.fromEntries(new FormData(event.currentTarget));
    setSaving(true);
    setError("");

    try {
      if (isImport) {
        const profiles = await readGuests(values.guestFile, defaultVouchers, cardEvent);
        const added = await addGuests(profiles);
        const issued = backendMode && cardEvent && added > 0 ? " QR codes generated." : "";
        notify(`${added} imported. ${profiles.length - added} duplicates skipped.${issued}`);
      } else {
        const profile = guestProfile(values, defaultVouchers, cardEvent);
        if (!profile) throw new Error("Complete the guest details.");
        if (!await addGuests([profile])) throw new Error("A guest with this identifier already exists.");
        notify(backendMode && cardEvent ? "Guest added and QR code generated." : "Guest added.");
      }
      close();
    } catch (issue) {
      setError(issue.message || "Couldn’t save your changes. Try again.");
    } finally {
      setSaving(false);
    }
  }

  return (
    <Dialog titleId="admin-dialog-title" onClose={() => { if (!saving) close(); }} className="bottom-sheet admin-dialog">
      <div className="sheet-handle" aria-hidden="true" />
      <h2 id="admin-dialog-title">{title}</h2>
      <form className="admin-form" onSubmit={submit}>
        {isImport ? (
          <>
            <p className="screen-description">Upload a CSV or Excel file using a guest template. Existing guests are skipped.</p>
            <TextField label="Guest list file" name="guestFile" type="file"
              accept=".csv,text/csv,.xlsx,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" />
            <div className="admin-template-links">
              <span>Download a template:</span>
              <a className="button button-secondary button-small" aria-label="Download CSV template" download="drink-pass-guest-template.csv"
                href={`data:text/csv;charset=utf-8,${encodeURIComponent(templateColumns.join(",") + "\r\n")}`}>
                CSV
              </a>
              <button type="button" className="button button-secondary button-small" aria-label="Download Excel template" onClick={async () => {
                try {
                  await downloadGuestTemplate(templateColumns, defaultVouchers);
                } catch {
                  setError("Couldn’t download the Excel template.");
                }
              }}>Excel</button>
            </div>
          </>
        ) : (
          <>
            <TextField label="Full name" name="Full name" />
            {!cardEvent && (
              <ChoiceField label="Identifier type" name="Identifier type" options={IDENTIFIER_TYPES.map((type) => [type, type])} />
            )}
            <TextField label={cardEvent ? "Staff ID" : "Identifier"} name={cardEvent ? "Staff ID" : "Identifier"} />
            <TextField label="Department" name="Department" />
            <ChoiceField label="Guest type" name="Guest type" value={guestType}
              onChange={(event) => setGuestType(event.target.value)} options={[["staff", "Staff"], ["manager", "Manager"]]} />
            {backendMode && guestType === "staff" && (
              <TextField label="Drink allowance" name="Drink allowance" type="number"
                min="0" max="2147483647" step="1" defaultValue={defaultVouchers} />
            )}
          </>
        )}
        {error && <p className="field-error" role="alert">{error}</p>}
        <div className="admin-form-actions">
          <button className="button button-secondary" type="button" onClick={close} disabled={saving}>Cancel</button>
          <button className="button button-primary" disabled={saving}>{isImport ? "Import" : "Save"}</button>
        </div>
      </form>
    </Dialog>
  );
}

export default function Admin() {
  const data = useEvent();
  const cardEvent = !backendMode || data.event?.usesCards === true;
  const canManageCards = backendMode && data.event?.usesCards === true;
  const session = useSession();
  const [active, setActive] = useState("overview");
  const [query, setQuery] = useState("");
  const [guestFilter, setGuestFilter] = useState("all");
  const [orderGroup, setOrderGroup] = useState("staff");
  const [panel, setPanel] = useState(null);
  const [date, setDate] = useState(backendMode ? "all" : "today");
  const [bartender, setBartender] = useState("all");
  const [notice, setNotice] = useState("");
  const [error, setError] = useState("");
  const today = localDate(Date.now());
  const dates = [...new Set(data.orders.map((order) => localDate(order.scannedAt)))].sort().reverse();
  const bartenders = [...new Set(data.orders.map((order) => order.bartender))].sort();
  const orders = data.orders.filter((order) =>
    (date === "all" || localDate(order.scannedAt) === (date === "today" ? today : date)) &&
    (bartender === "all" || bartender === order.bartender),
  );
  const search = query.trim().toLowerCase();
  const servedGuests = new Set(data.orders.map((order) => order.guest?.id).filter(Boolean));
  const guests = data.guests.filter((guest) => [guest.fullName, guest.identifier, guest.department, guest.role]
    .some((value) => value.toLowerCase().includes(search)) && (
    guestFilter === "all" ||
    (guestFilter === "staff" && guest.role !== "manager") ||
    (guestFilter === "managers" && guest.role === "manager") ||
    (guestFilter === "waiting" && !servedGuests.has(guest.id))));
  const drinkCounts = new Map();
  for (const order of orders) drinkCounts.set(order.drink, (drinkCounts.get(order.drink) ?? 0) + 1);
  const topDrinks = [...drinkCounts].filter(([drink]) => drink)
    .sort((first, second) => second[1] - first[1] || first[0].localeCompare(second[0])).slice(0, 4);
  const orderRows = orders.map((order) => [
    order.drink, order.guest.fullName,
    localDate(order.scannedAt), formatTime(order.scannedAt), order.bartender,
  ]);
  const report = cardEvent ? cardReport(orders) : null;
  // One date selected: every row would repeat it, so the on-screen log drops the column.
  const showDate = date === "all";
  const logColumns = DETAIL_COLUMNS.filter((_, index) => showDate || index !== DATE_COLUMN);

  async function exportSpreadsheet() {
    setError("");
    try {
      const eventId = data.event ? `-${data.event.id.slice(0, 8)}` : "";
      await downloadWorkbook(report ? cardReportSheets(report) : [ORDER_COLUMNS, ...orderRows],
        `${backendMode ? "" : "demo-"}drink-pass-served-drinks${eventId}.xlsx`);
    } catch {
      setError("Couldn’t export the spreadsheet. Try again.");
    }
  }

  return (
    <>
      <section className={`admin-screen admin-${active}`} aria-label="Admin workspace">
        <header className="admin-topbar">
          <div className="admin-topbar-inner">
            <span className="admin-brand">
              <span className="admin-brand-mark">
                <img src="/assets/brand/mark.svg" alt="Drink Pass" width="26" height="26" />
              </span>
              <span className="admin-brand-name" aria-hidden="true">Drink Pass</span>
            </span>
            <nav className="admin-tabs" aria-label="Admin sections">
              {NAV_TABS.map(({ id, label }) => (
                <button key={id} type="button" aria-current={id === active ? "page" : undefined}
                  onClick={() => { setActive(id); setNotice(""); setError(""); }}>
                  {label}
                </button>
              ))}
            </nav>
            <div className="admin-topbar-end">
              {data.event && <EventButton event={data.event} onOpen={() => setPanel({ type: "events" })} />}
              {!backendMode && <span className="admin-demo-badge">Demo mode</span>}
              {session && (
                <div className="admin-account">
                  <span className="admin-avatar" title={session.email} aria-hidden="true">
                    {(session.email || "?").slice(0, 1).toUpperCase()}
                  </span>
                  <button type="button" className="admin-sign-out" onClick={session.signOut}
                    aria-label="Sign out" title={session.email ? `Sign out ${session.email}` : "Sign out"}>
                    <Icon path={ICONS.signOut} />
                  </button>
                </div>
              )}
            </div>
          </div>
        </header>
        <div className="admin-workspace">
          <div className="admin-content">
            <div className="admin-page-header">
              <ScreenTitle>
                {TABS[active][0]}
                {active === "guests" && <span className="admin-title-count">{data.guests.length}</span>}
                {active === "orders" && <span className="admin-title-count">{orders.length}</span>}
              </ScreenTitle>
              <div className="admin-page-actions">
                {active === "guests" && (
                  <>
                    {canManageCards && (
                      <button className="button button-secondary" disabled={!data.guests.length}
                        onClick={() => setPanel({ type: "bulk-cards" })}>Download all cards</button>
                    )}
                    <button className="button button-secondary" onClick={() => setPanel({ type: "import" })}>Import</button>
                    <button className="button button-primary" onClick={() => setPanel({ type: "add-guest" })}>Add guest</button>
                  </>
                )}
                {active === "orders" && (
                  <>
                    <button className="button button-secondary" onClick={() => window.print()}>Export PDF</button>
                    <button className="button button-primary" onClick={exportSpreadsheet}>Export spreadsheet</button>
                  </>
                )}
              </div>
            </div>
            {active === "overview" && (
              <Overview guests={data.guests} orders={data.orders} onShowOrders={() => setActive("orders")} />
            )}
            {active === "guests" && (
              <>
                <div className="admin-search">
                  <input className="text-field" type="search" aria-label="Search guests" placeholder="Search by name, Staff ID or department"
                    value={query} onChange={(event) => setQuery(event.target.value)} />
                  <div className="admin-segmented" role="group" aria-label="Show guests">
                    {[["all", "All"], ["staff", "Staff"], ["managers", "Managers"], ["waiting", "Not yet served"]].map(([id, label]) => (
                      <button key={id} type="button" aria-pressed={guestFilter === id} onClick={() => setGuestFilter(id)}>{label}</button>
                    ))}
                  </div>
                  <p className="admin-result-count" aria-live="polite">
                    {search || guestFilter !== "all"
                      ? `Showing ${guests.length} of ${data.guests.length}`
                      : `${data.guests.length} ${data.guests.length === 1 ? "guest" : "guests"}`}
                  </p>
                </div>
                {guests.length > 0 && (
                  <ul className="guest-grid" aria-label="Guests">
                    {guests.map((guest) => <GuestCard key={guest.id} guest={guest}
                      onManage={canManageCards ? () => setPanel({ type: "guest-card", guest }) : null} />)}
                  </ul>
                )}
                {!data.guests.length && (
                  <p className="admin-empty">No guests yet. Import a guest list or add a guest.</p>
                )}
                {data.guests.length > 0 && !guests.length && (
                  <p className="admin-empty">{search ? <>No guests match “{query.trim()}”.</> : "No guests in this group."}</p>
                )}
              </>
            )}
            {active === "orders" && (
              <>
                {topDrinks.length > 0 && (
                  <dl className="top-drinks" aria-label="Most served drinks">
                    {topDrinks.map(([drink, count]) => (
                      <div className="top-drink" key={drink}><dt>{drink}</dt><dd>{count}</dd></div>
                    ))}
                  </dl>
                )}
                <div className="admin-filters">
                  <label className="admin-filter">
                    <span>Date</span>
                    <select aria-label="Filter by date" value={date} onChange={(event) => setDate(event.target.value)}>
                      <option value="today">Today</option>
                      <option value="all">All dates</option>
                      {dates.filter((item) => item !== today).map((item) => <option key={item} value={item}>{formatEventDate(item)}</option>)}
                    </select>
                  </label>
                  <label className="admin-filter">
                    <span>Bartender</span>
                    <select aria-label="Filter by bartender" value={bartender} onChange={(event) => setBartender(event.target.value)}>
                      <option value="all">All bartenders</option>
                      {bartenders.map((name) => <option key={name} value={name}>{name}</option>)}
                    </select>
                  </label>
                  <p className="admin-total"><strong>{orders.length}</strong> {orders.length === 1 ? "drink" : "drinks"} served</p>
                </div>
                {report ? (
                  <>
                    <div className="card-orders-summary">
                      {report.map(({ role, title, total, countRows }) => (
                        <section className={`card-orders-total${role === orderGroup ? " is-selected" : ""}`} key={role} aria-label={title}>
                          <h2>{title}</h2>
                          <p className="card-orders-count">{total} {total === 1 ? "drink" : "drinks"}</p>
                          <p className="card-orders-detail">
                            {countRows.length} {countRows.length === 1 ? "guest" : "guests"}
                            {orders.length > 0 && ` · ${Math.round((total / orders.length) * 100)}% of drinks`}
                          </p>
                        </section>
                      ))}
                    </div>
                    {orders.length > 0 && (
                      <div className="admin-segmented card-orders-switch" role="group" aria-label="Show order log for">
                        {report.map(({ role, title, total }) => (
                          <button key={role} type="button" aria-pressed={orderGroup === role} onClick={() => setOrderGroup(role)}>
                            {title} <span className="card-orders-switch-count">{total}</span>
                          </button>
                        ))}
                      </div>
                    )}
                    {report.filter(({ role }) => role === orderGroup && orders.length > 0).map(({ role, title, detailRows }) => (
                      <section className="card-orders" key={role} aria-label="Order log">
                        {detailRows.length > 0 ? (
                          <div className="admin-table-panel">
                            <ReportTable columns={logColumns} rows={detailRows.map((row) => row.filter((_, index) => showDate || index !== DATE_COLUMN))} />
                          </div>
                        ) : <p className="overview-empty">No drinks for {title.toLowerCase()} match these filters.</p>}
                      </section>
                    ))}
                  </>
                ) : <ul className="admin-list order-list">
                  {orders.map((order) => (
                    <li key={order.id}>
                      <div>{order.drink} · {formatTime(order.scannedAt)}</div>
                      <div>{order.guest.fullName}{order.guest.identifier && ` · ${order.guest.identifier}`}</div>
                    </li>
                  ))}
                </ul>}
                {!orders.length && <p className="screen-description">No served drinks match these filters.</p>}
              </>
            )}
            {notice && <p className="screen-description" role="status">{notice}</p>}
            {error && <p className="field-error" role="alert">{error}</p>}
          </div>
        </div>
      </section>
      {active === "orders" && (
        <section className="print-orders">
          <h1>Drink Pass · Served drinks</h1>
          {!backendMode && <p>Demo mode</p>}
          {data.event && <p>{data.event.name} · {data.event.date}</p>}
          <p>{date === "today" ? today : date === "all" ? "All dates" : date} · {bartender === "all" ? "All bartenders" : bartender}</p>
          {report ? report.map(({ role, title, total, countRows, detailRows }) => (
            <section className="card-orders" key={role}>
              <h2>{title}</h2>
              <p>Total drinks {total}</p>
              <ReportTable columns={COUNT_COLUMNS} rows={countRows} />
              <ReportTable columns={DETAIL_COLUMNS} rows={detailRows} />
            </section>
          )) : <ReportTable columns={ORDER_COLUMNS} rows={orderRows} />}
        </section>
      )}
      {panel?.type === "events" && data.event && (
        <EventSwitcher event={data.event} events={data.events ?? [data.event]}
          onCreate={() => setPanel({ type: "event" })} close={() => setPanel(null)} />
      )}
      {panel?.type === "event" && <EventDialog close={() => setPanel(null)} />}
      {panel?.type === "guest-card" && canManageCards && (
        <GuestCardDialog event={data.event} guest={panel.guest} close={() => setPanel(null)} />
      )}
      {panel?.type === "bulk-cards" && canManageCards && (
        <BulkCardDialog event={data.event} guestCount={data.guests.length} close={() => setPanel(null)} />
      )}
      {(panel?.type === "import" || panel?.type === "add-guest") && (
        <AdminDialog panel={panel} notify={setNotice} close={() => setPanel(null)}
          defaultVouchers={data.event?.defaultVouchers ?? INITIAL_VOUCHERS} cardEvent={cardEvent} />
      )}
    </>
  );
}

function GuestCard({ guest, onManage }) {
  const manager = guest.role === "manager";
  const allowance = Number(guest.allowance);
  const remaining = Number(guest.remaining) || 0;
  // Dots read at a glance for the usual small allowances; larger ones get the count alone.
  const dots = !manager && Number.isInteger(allowance) && allowance > 0 && allowance <= 10;
  return (
    <li className="guest-card">
      <div className="guest-card-top">
        <span className="guest-avatar" aria-hidden="true">{initials(guest.fullName)}</span>
        <div className="guest-card-who">
          <h2 className="guest-card-name">{guest.fullName}</h2>
          <p className="guest-card-meta">{guest.identifier} · {guest.department}</p>
        </div>
        <span className={`guest-type${manager ? " is-manager" : ""}`}>{manager ? "Manager" : "Staff"}</span>
      </div>
      <div className="guest-card-bottom">
        <span className={`guest-balance${!manager && remaining === 0 ? " is-empty" : ""}`}>
          {dots && (
            <span className="guest-dots" aria-hidden="true">
              {Array.from({ length: allowance }, (_, index) => (
                <span key={index} className={`guest-dot${index < remaining ? " is-left" : ""}`} />
              ))}
            </span>
          )}
          {manager ? "Uncapped" : `${remaining} left`}
        </span>
        {onManage && (
          <button type="button" className="button button-small guest-card-link" aria-label={`Manage QR for ${guest.fullName}`}
            onClick={onManage}>QR code</button>
        )}
      </div>
    </li>
  );
}

function ReportTable({ columns, rows }) {
  return (
    <table>
      <thead><tr>{columns.map((label) => <th scope="col" key={label}>{label}</th>)}</tr></thead>
      <tbody>{rows.map((row, index) => (
        <tr key={index}>{row.map((cell, column) => <td key={columns[column]}>{cell}</td>)}</tr>
      ))}</tbody>
    </table>
  );
}

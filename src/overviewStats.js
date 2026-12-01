import { localDate } from "./demoEventStore.js";

const LATEST = 8;

const guestKey = (guest) => guest?.id ?? guest?.staffId ?? guest?.identifier ?? guest?.fullName;

/**
 * Figures for the Admin overview, computed from the same guests and orders
 * that the Guests and Orders pages show.
 */
export function overviewStats(guests, orders) {
  const staff = guests.filter((guest) => guest.role !== "manager");
  const staffAllowance = staff.reduce((sum, guest) => sum + (Number(guest.allowance) || 0), 0);
  const staffLeft = staff.reduce((sum, guest) => sum + (Number(guest.remaining) || 0), 0);
  const usedUp = staff.filter((guest) => Number(guest.allowance) > 0 && Number(guest.remaining) === 0).length;

  const managerDrinks = orders.filter((order) => order.guest?.role === "manager").length;
  const servedGuests = new Set(orders.map((order) => guestKey(order.guest)));
  const sorted = [...orders].sort((first, second) => second.scannedAt - first.scannedAt);

  // Hours of the most recent day with drinks, from its first to its last hour.
  const day = sorted.length ? localDate(sorted[0].scannedAt) : null;
  const dayOrders = sorted.filter((order) => localDate(order.scannedAt) === day);
  const hours = dayOrders.map((order) => new Date(order.scannedAt).getHours());
  const perHour = hours.length
    ? Array.from({ length: Math.max(...hours) - Math.min(...hours) + 1 }, (_, index) => {
      const hour = Math.min(...hours) + index;
      return { hour, drinks: hours.filter((value) => value === hour).length };
    })
    : [];

  const counts = new Map();
  for (const order of orders) counts.set(order.bartender, (counts.get(order.bartender) ?? 0) + 1);
  const byBartender = [...counts].map(([name, drinks]) => ({ name: name || "Unknown", drinks }))
    .sort((first, second) => second.drinks - first.drinks || first.name.localeCompare(second.name));

  return {
    drinks: { total: orders.length, staff: orders.length - managerDrinks, managers: managerDrinks },
    guests: {
      total: guests.length,
      served: servedGuests.size,
      share: guests.length ? Math.round((servedGuests.size / guests.length) * 100) : 0,
    },
    staffDrinks: { left: staffLeft, allowance: staffAllowance, usedUp, staffGuests: staff.length },
    lastDrink: sorted[0] ?? null,
    perHour: { day, hours: perHour },
    byBartender,
    latest: sorted.slice(0, LATEST),
  };
}

/** "just now", "4 min ago", "2 h ago", or a date for anything older than a day. */
export function timeAgo(timestamp, now = Date.now()) {
  const minutes = Math.floor((now - timestamp) / 60000);
  if (minutes < 1) return "just now";
  if (minutes < 60) return `${minutes} min ago`;
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return `${hours} h ago`;
  return localDate(timestamp);
}

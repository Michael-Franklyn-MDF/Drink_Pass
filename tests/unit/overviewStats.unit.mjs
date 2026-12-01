import assert from "node:assert/strict";
import test from "node:test";
import { overviewStats, timeAgo } from "../../src/overviewStats.js";

const at = (day, hour, minute = 0) => new Date(2026, 11, day, hour, minute).getTime();
const staff = (id, allowance, remaining) => ({ id, fullName: id, role: "staff", allowance, remaining });
const manager = (id) => ({ id, fullName: id, role: "manager", allowance: 5, remaining: null });
const order = (id, guest, scannedAt, bartender) => ({
  id, guest: { id: guest.id, fullName: guest.fullName, role: guest.role }, scannedAt, bartender,
});

test("overview figures summarise guests and drinks", () => {
  const ann = staff("ann", 5, 3);
  const bo = staff("bo", 2, 0);
  const cy = staff("cy", 5, 5);
  const max = manager("max");
  const orders = [
    order("o1", ann, at(11, 22, 10), "Bar 1"), // an earlier day: counted, not charted
    order("o2", ann, at(12, 18, 5), "Bar 1"),
    order("o3", bo, at(12, 18, 40), "Bar 2"),
    order("o4", bo, at(12, 20, 15), "Bar 1"),
    order("o5", max, at(12, 20, 50), "Bar 2"),
  ];
  const stats = overviewStats([ann, bo, cy, max], orders);

  assert.deepEqual(stats.drinks, { total: 5, staff: 4, managers: 1 });
  assert.deepEqual(stats.guests, { total: 4, served: 3, share: 75 });
  assert.deepEqual(stats.staffDrinks, { left: 8, allowance: 12, usedUp: 1, staffGuests: 3 });
  assert.equal(stats.lastDrink.id, "o5");
  assert.equal(stats.perHour.day, "2026-12-12");
  assert.deepEqual(stats.perHour.hours, [{ hour: 18, drinks: 2 }, { hour: 19, drinks: 0 }, { hour: 20, drinks: 2 }]);
  assert.deepEqual(stats.byBartender, [{ name: "Bar 1", drinks: 3 }, { name: "Bar 2", drinks: 2 }]);
  assert.deepEqual(stats.latest.map((item) => item.id), ["o5", "o4", "o3", "o2", "o1"]);
});

test("an event with no drinks has empty figures", () => {
  const stats = overviewStats([staff("ann", 5, 5)], []);
  assert.deepEqual(stats.drinks, { total: 0, staff: 0, managers: 0 });
  assert.deepEqual(stats.guests, { total: 1, served: 0, share: 0 });
  assert.equal(stats.lastDrink, null);
  assert.deepEqual(stats.perHour, { day: null, hours: [] });
  assert.deepEqual(stats.byBartender, []);
  assert.deepEqual(overviewStats([], []).guests, { total: 0, served: 0, share: 0 });
});

test("time since the last drink reads naturally", () => {
  const now = at(12, 21, 0);
  assert.equal(timeAgo(now - 20_000, now), "just now");
  assert.equal(timeAgo(now + 60_000, now), "just now");
  assert.equal(timeAgo(now - 4 * 60_000, now), "4 min ago");
  assert.equal(timeAgo(now - 2 * 3_600_000, now), "2 h ago");
  assert.equal(timeAgo(at(10, 20), now), "2026-12-10");
});

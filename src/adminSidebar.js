// Shared by Admin and its loading skeleton, so both open with the same sidebar width.
const SIDEBAR_KEY = "drink-pass-admin-sidebar";

export function readCollapsed() {
  try {
    return localStorage.getItem(SIDEBAR_KEY) === "collapsed";
  } catch {
    return false;
  }
}

export function saveCollapsed(collapsed) {
  try {
    localStorage.setItem(SIDEBAR_KEY, collapsed ? "collapsed" : "expanded");
  } catch {
    // The preference is a convenience; ignore storage failures.
  }
}

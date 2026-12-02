import { lazy, Suspense, useSyncExternalStore } from "react";
import { backendMode } from "./eventStore.js";
import AdminSkeleton from "./AdminSkeleton.jsx";
import { getAppRole, Screen, ScreenTitle, Shell } from "./ui.jsx";

const LiveEventGate = lazy(() => import("./LiveEventGate.jsx"));
const Admin = lazy(() => import("./Admin.jsx"));
const Bartender = lazy(() => import("./Bartender.jsx"));
const desktopViewport = window.matchMedia("(min-width: 800px)");

function subscribeToViewport(callback) {
  desktopViewport.addEventListener("change", callback);
  return () => desktopViewport.removeEventListener("change", callback);
}

function DesktopAdmin({ children }) {
  const desktop = useSyncExternalStore(subscribeToViewport, () => desktopViewport.matches);
  return desktop ? children : (
    <Screen role="Admin">
      <div className="screen-content">
        <ScreenTitle description="Open this Admin link on a computer or widen your browser window.">
          Open Admin on a desktop
        </ScreenTitle>
      </div>
    </Screen>
  );
}

export default function App() {
  const mode = getAppRole();
  if (mode === "cards") {
    return (
      <Shell role="Physical cards">
        <Screen role="Physical cards">
          <div className="screen-content">
            <ScreenTitle description="Show your card to the bartender.">Use your physical Drink Pass card</ScreenTitle>
          </div>
        </Screen>
      </Shell>
    );
  }
  const role = mode[0].toUpperCase() + mode.slice(1);
  const screen = mode === "admin" ? <Admin /> : <Bartender />;
  const operator = backendMode ? <LiveEventGate role={role}>{screen}</LiveEventGate> : screen;

  return (
    <Shell role={role}>
      <Suspense fallback={mode === "admin" && desktopViewport.matches
        ? <AdminSkeleton />
        : <p className="loading" role="status">Loading Drink Pass…</p>}>
        {mode === "admin" ? <DesktopAdmin>{operator}</DesktopAdmin> : operator}
      </Suspense>
    </Shell>
  );
}

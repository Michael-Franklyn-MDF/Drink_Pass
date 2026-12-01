import { createContext, useContext } from "react";

// Provided by LiveEventGate when signed in to the live backend; null in demo mode.
export const SessionContext = createContext(null);

export const useSession = () => useContext(SessionContext);

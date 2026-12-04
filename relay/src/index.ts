// The Worker's entry point: just the Hono app. Workers treat every export of
// this file as an entry point, so app.ts's other exports (for tests) stay out.
import app from "./app";

export default app;

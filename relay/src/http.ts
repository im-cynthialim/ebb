// The relay's error format and JSON body parsing. Routing, JSON responses and
// the body size limit come from Hono (see app.ts).

import type { ValidationIssue } from "./validation/document";

/** Largest request body accepted. */
export const MAX_BODY_BYTES = 256 * 1024;

export class HttpError extends Error {
  constructor(
    public status: number,
    public code: string,
    message: string,
    public issues?: ValidationIssue[],
    public headers: Record<string, string> = {},
    /** Extra fields for the error object, e.g. `ids` on a tick conflict. */
    public details: Record<string, unknown> = {},
  ) {
    super(message);
  }
}

/** `{ "error": { "code", "message", "issues"?, … } }` with the error's status and headers. */
export function errorResponse(error: HttpError): Response {
  const body = {
    error: { code: error.code, message: error.message, ...(error.issues && { issues: error.issues }), ...error.details },
  };
  return Response.json(body, { status: error.status, headers: { "Cache-Control": "no-store", ...error.headers } });
}

/** Throws 422 with `issues` if there are any. */
export function rejectIssues(issues: ValidationIssue[], code: string, what: string) {
  if (issues.length === 0) return;
  const count = issues.length === 1 ? "1 problem" : `${issues.length} problems`;
  throw new HttpError(422, code, `${what} has ${count}. See "issues".`, issues);
}

/** Reads the body as JSON. (Hono's bodyLimit has already capped its size.) */
export async function readJSON(request: Request): Promise<unknown> {
  const text = await request.text();
  if (text.trim() === "") throw new HttpError(400, "bad_json", "Expected a JSON body.");
  try {
    return JSON.parse(text);
  } catch (e) {
    throw new HttpError(400, "bad_json", `The body isn't valid JSON: ${(e as Error).message}`);
  }
}

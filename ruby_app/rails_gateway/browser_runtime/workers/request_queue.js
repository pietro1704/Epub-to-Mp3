// Stub (red): runs requests concurrently and ignores cancel.
export function createRequestQueue(handler) {
  return { push(request) { return handler(request) }, cancel() {} }
}

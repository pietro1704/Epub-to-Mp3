/** Scrolls the narrated passage into view, once for each request to see it. */
export const audioRevealer = () => {
  let revealed = 0
  return (root, request) => {
    if (!request || request === revealed) return
    const mark = root?.querySelector("[data-reader-audio]")
    if (!mark) return
    revealed = request
    mark.scrollIntoView({ block: "center" })
  }
}

import assert from "node:assert/strict"
import test from "node:test"
import { findInPages, locatePassage } from "runtime/pdf_passage"

test("a second lookup does not read the pages again", () => {
  let reads = 0
  const counted = (items) => new Proxy(items, {
    get(target, key, receiver) {
      if (/^\d+$/.test(String(key))) reads++
      return Reflect.get(target, key, receiver)
    }
  })
  const pages = new Map(Array.from({ length: 50 }, (_, index) =>
    [ index + 1, counted([ `Page ${index + 1} opens here.`, `The lantern number ${index + 1} crosses the river.` ]) ]))

  const first = locatePassage(pages, "lantern number 7 crosses", 1, Infinity)
  assert.equal(first[0].page, 7)
  const afterFirst = reads
  assert.equal(locatePassage(pages, "lantern number 42 crosses", 1, Infinity)[0].page, 42)
  assert.equal(findInPages(pages, "lantern number 9 crosses")[0][0].page, 9)
  assert.equal(reads, afterFirst)

  // A page drawn again brings new items, which are read.
  pages.set(7, counted([ "Replaced words entirely." ]))
  assert.equal(locatePassage(pages, "Replaced words", 1, Infinity)[0].page, 7)
  assert.equal(reads, afterFirst + 1)
})

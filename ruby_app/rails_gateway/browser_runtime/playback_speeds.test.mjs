import test from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"

// The iPhone 16e app is the reference: its player offers PlaybackRate.primaryRates.
const here = new URL("../../../", import.meta.url)
const swift = readFileSync(new URL("ios/EpubToMp3/EpubToMp3/Features/Playback/Services/PlaybackRate.swift", here), "utf8")
const names = swift.match(/primaryRates: \[PlaybackRate\] = \[([^\]]*)\]/)[1].split(",").map(name => name.trim().slice(1))
const ios = names.map(name => Number(swift.match(new RegExp(`case ${name} = ([0-9.]+)`))[1]))

test("the web player speed menu offers exactly the 16e rates", () => {
  const view = readFileSync(new URL("ruby_app/rails_gateway/app/views/progress/_player.html.erb", here), "utf8")
  const rates = JSON.parse(view.match(/<% \[([0-9., ]+)\]\.each do \|rate\| %>/)[0].match(/\[(.*)\]/)[0])
  assert.deepEqual(rates, ios)
})

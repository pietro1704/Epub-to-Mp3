import assert from "node:assert/strict"
import test from "node:test"

// WEB-SETTINGS-FALLBACKS (iPhone settings.onlineFallback / automaticSystemFallback).
import { automaticSystemFallback, onlineFallbackAllowed, withAutomaticSystemFallback, withOnlineFallback } from "../app/javascript/runtime/tts_preferences.js"
import { loadTtsPreferences as loadDefaults, faber as faberVoice } from "../app/javascript/runtime/tts_preferences.js"

test("online fallback is off by default and follows the consent", () => {
  const defaults = loadDefaults(undefined)
  assert.equal(onlineFallbackAllowed(defaults), false)
  assert.equal(onlineFallbackAllowed(withOnlineFallback(defaults, true)), true)
})

test("withdrawing the consent returns an Edge primary to Piper, keeping the rest", () => {
  const edgePrimary = { ...loadDefaults(undefined), primary: { engine: "edge", model_id: null, voice: null }, allow_online_fallback: true }
  const next = withOnlineFallback(edgePrimary, false)
  assert.equal(next.allow_online_fallback, false)
  assert.deepEqual(next.primary, faberVoice)
  assert.equal(next.secondary.engine, "system")
})

test("automatic system fallback is on by default (policy 2) and off means policy 3", () => {
  const defaults = loadDefaults(undefined)
  assert.equal(automaticSystemFallback(defaults), true)
  const off = withAutomaticSystemFallback(defaults, false)
  assert.equal(off.policy_version, 3)
  assert.equal(automaticSystemFallback(off), false)
  assert.equal(withAutomaticSystemFallback(off, true).policy_version, 2)
})

test("preferences saved without a policy version read as not automatic, matching strict jobs", () => {
  assert.equal(automaticSystemFallback({ primary: faberVoice, secondary: null, allow_online_fallback: false }), false)
})

test("withdrawing the Edge consent drops a secondary that would now repeat the Piper primary, as Rust does", () => {
  const edgePrimary = { ...loadDefaults(undefined), primary: { engine: "edge", model_id: null, voice: null }, secondary: { ...faberVoice }, allow_online_fallback: true }
  assert.equal(withOnlineFallback(edgePrimary, false).secondary, null)
})

test("a saved Edge primary without consent loads as the default Piper voice", () => {
  const stored = JSON.stringify({ policy_version: 2, primary: { engine: "edge", model_id: null, voice: null }, secondary: { ...faberVoice }, allow_online_fallback: false })
  const loaded = loadDefaults({ getItem: () => stored })
  assert.deepEqual(loaded.primary, faberVoice)
  assert.equal(loaded.secondary, null)
})

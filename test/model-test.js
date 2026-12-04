// Unit tests for Model.js (pure logic). Run: node test/model-test.js
"use strict"
const fs = require("fs")
const path = require("path")
const vm = require("vm")
const assert = require("assert")

const source = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8")
  .split("\n").filter(l => !l.startsWith(".pragma") && !l.startsWith(".import")).join("\n")
const sandbox = { module: { exports: {} } }
vm.runInNewContext(source, sandbox)
const M = sandbox.module.exports

let passed = 0
function test(name, fn) {
  try {
    fn()
    passed++
  } catch (e) {
    console.error("FAIL " + name + "\n  " + e.message)
    process.exitCode = 1
  }
}

const remote = (over) => Object.assign({ name: "r", type: "drive", mountable: true, enabled: true, mounted: true,
  state: "mounted", uploadsInProgress: 0, uploadsQueued: 0 }, over)
const status = (remotes, over) => Object.assign({ ok: true, rcloneInstalled: true, remotes: remotes }, over)

test("parseStatus rejects garbage", () => {
  assert.strictEqual(M.parseStatus("not json").ok, false)
  assert.strictEqual(M.parseStatus("").ok, false)
})

test("parseStatus normalises and bounds", () => {
  const raw = JSON.stringify({ ok: true, rclone: { installed: true, version: "v1.76.0" }, daemon: true,
    service: { installed: true, ours: true, active: "active" },
    remotes: [{ name: "<img src=x>", state: "signin", cacheBytes: -5, signin: true }] })
  const s = M.parseStatus(raw)
  assert.strictEqual(s.ok, true)
  assert.strictEqual(s.serviceActive, true)
  assert.strictEqual(s.remotes[0].name, "<img src=x>")  // stays plain text; QML renders it PlainText
  assert.strictEqual(s.remotes[0].cacheBytes, 0)
  assert.strictEqual(s.remotes[0].signin, true)
})

test("barState: not installed", () => {
  assert.strictEqual(M.barState(status([], { rcloneInstalled: false })), "not-installed")
})

test("barState: idle when nothing enabled", () => {
  assert.strictEqual(M.barState(status([remote({ enabled: false, mounted: false, state: "unmounted" })])), "idle")
  assert.strictEqual(M.barState(status([])), "idle")
})

test("barState: ok / uploading / alert", () => {
  assert.strictEqual(M.barState(status([remote()])), "ok")
  assert.strictEqual(M.barState(status([remote({ state: "uploading" })])), "uploading")
  assert.strictEqual(M.barState(status([remote({ state: "signin" })])), "alert")
})

test("barState honours held alerts (no red on a single bad poll)", () => {
  const s = status([remote({ state: "unreachable" })])
  assert.strictEqual(M.barState(s, {}), "ok")
  assert.strictEqual(M.barState(s, { r: true }), "alert")
})

test("updateAlerts: needs two polls, notifies once", () => {
  const rs = [remote({ state: "unreachable" })]
  let a = M.updateAlerts(rs, {}, {}, 2)
  assert.strictEqual(a.held.r, false)
  assert.strictEqual(a.notify.length, 0)
  a = M.updateAlerts(rs, a.streaks, a.notified, 2)
  assert.strictEqual(a.held.r, true)
  assert.strictEqual(a.notify.length, 1)
  a = M.updateAlerts(rs, a.streaks, a.notified, 2)
  assert.strictEqual(a.notify.length, 0, "no repeat notification")
})

test("updateAlerts: sign-in shows at once", () => {
  const a = M.updateAlerts([remote({ state: "signin" })], {}, {}, 2)
  assert.strictEqual(a.held.r, true)
  assert.deepStrictEqual(Array.from(a.notify.map(n => n.state)), ["signin"])
})

test("updateAlerts: recovery clears, a new failure notifies again", () => {
  let a = M.updateAlerts([remote({ state: "signin" })], {}, {}, 2)
  a = M.updateAlerts([remote({ state: "mounted" })], a.streaks, a.notified, 2)
  assert.deepStrictEqual(Object.keys(a.notified), [])
  a = M.updateAlerts([remote({ state: "signin" })], a.streaks, a.notified, 2)
  assert.strictEqual(a.notify.length, 1)
})

test("updateAlerts: a changed problem notifies again", () => {
  let a = M.updateAlerts([remote({ state: "signin" })], {}, {}, 2)
  a = M.updateAlerts([remote({ state: "mount-failed" })], a.streaks, a.notified, 2)
  a = M.updateAlerts([remote({ state: "mount-failed" })], a.streaks, a.notified, 2)
  assert.deepStrictEqual(Array.from(a.notify.map(n => n.state)), ["mount-failed"])
})

test("providerMatches", () => {
  assert.strictEqual(M.providerMatches("", "AWS"), true)
  assert.strictEqual(M.providerMatches("AWS,Ceph", "Ceph"), true)
  assert.strictEqual(M.providerMatches("AWS,Ceph", "Minio"), false)
  assert.strictEqual(M.providerMatches("!AWS", "Minio"), true)
  assert.strictEqual(M.providerMatches("!AWS", "AWS"), false)
})

const s3 = { Name: "s3", Options: [
  { Name: "provider", Examples: [{ Value: "AWS" }, { Value: "Minio" }], Exclusive: false },
  { Name: "region", Provider: "AWS", Examples: [{ Value: "us-east-1", Provider: "AWS" }] },
  { Name: "endpoint", Provider: "Minio" },
  { Name: "secret_access_key", IsPassword: true },
  { Name: "upload_cutoff", Advanced: true }
] }

test("visibleOptions filters by provider and advanced", () => {
  const names = (vals, adv) => Array.from(M.visibleOptions(s3, vals, adv).map(o => o.Name))
  assert.deepStrictEqual(names({ provider: "AWS" }, false), ["provider", "region", "secret_access_key"])
  assert.deepStrictEqual(names({ provider: "Minio" }, false), ["provider", "endpoint", "secret_access_key"])
  assert.ok(names({ provider: "AWS" }, true).includes("upload_cutoff"))
})

test("fieldKind", () => {
  assert.strictEqual(M.fieldKind({ Type: "bool" }), "bool")
  assert.strictEqual(M.fieldKind({ Examples: [{ Value: "a" }], Exclusive: true }), "choice")
  assert.strictEqual(M.fieldKind({ Examples: [{ Value: "a" }] }), "suggest")
  assert.strictEqual(M.fieldKind({ IsPassword: true }), "password")
  assert.strictEqual(M.fieldKind({}), "text")
})

test("buildParameters keeps only set, non-default values", () => {
  const opts = [{ Name: "a", Default: "x" }, { Name: "b", Default: "" }, { Name: "c", Default: "" }]
  assert.deepStrictEqual(JSON.parse(JSON.stringify(M.buildParameters(opts, { a: "x", b: "y", c: "" }))), { b: "y" })
})

test("missingRequired", () => {
  const opts = [{ Name: "apple_id", Required: true }, { Name: "service", Required: true, Default: "drive" }]
  assert.deepStrictEqual(Array.from(M.missingRequired(opts, {})), ["apple_id"])
  assert.deepStrictEqual(Array.from(M.missingRequired(opts, { apple_id: "me" })), [])
})

test("validRemoteName", () => {
  for (const ok of ["iCloud", "gdrive", "work drive", "s3-backup", "a.b", "me@x"]) assert.ok(M.validRemoteName(ok), ok)
  for (const bad of ["", "-x", " x", "a/b", "..", "a..b", "x:y", "<img>"]) assert.ok(!M.validRemoteName(bad), bad)
})

test("configStep", () => {
  assert.strictEqual(M.configStep({ State: "" }).done, true)
  const q = M.configStep({ State: "2fa_do", Option: { Name: "config_2fa" }, Error: "2FA codes can't be blank" })
  assert.strictEqual(q.done, false)
  assert.strictEqual(q.state, "2fa_do")
  assert.strictEqual(q.error, "2FA codes can't be blank")
})

test("answerText", () => {
  assert.strictEqual(M.answerText({ Type: "bool" }, true), "true")
  assert.strictEqual(M.answerText({ Type: "bool" }, "false"), "false")
  assert.strictEqual(M.answerText({ Type: "string" }, 123456), "123456")
})

test("rowActions", () => {
  assert.deepStrictEqual(Array.from(M.rowActions(remote({ state: "signin" }))), ["signin", "refresh", "open"])
  assert.deepStrictEqual(Array.from(M.rowActions(remote({ mounted: false, state: "unmounted" }))), [])
  assert.deepStrictEqual(Array.from(M.rowActions(remote({ mountable: false }))), [])
})

test("formatBytes", () => {
  assert.strictEqual(M.formatBytes(0), "0 B")
  assert.strictEqual(M.formatBytes(1500), "1.5 KB")
  assert.strictEqual(M.formatBytes(250e9), "250 GB")
})

console.log(passed + " model tests passed")

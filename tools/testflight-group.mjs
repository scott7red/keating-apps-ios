// After an upload: waits for App Store Connect to finish processing the build, then adds it to the app's public
// TestFlight group (the group behind the public link), so the people on the link get it. If Apple still wants
// to review this build for outside testers, it is sent for that review.
//   node tools/testflight-group.mjs <bundleId> <buildNumber> [group name, default "Public testers"]
// Needs ASC_KEY_ID, ASC_ISSUER_ID and the key file at $ASC_KEY_PATH.
// It never fails the run: the upload already worked. Anything it can't do is printed as a warning to finish by
// hand in App Store Connect (TestFlight > the group > Builds > +).
// Apple can call a build VALID a little before it lets anyone use it: the add then answers 404 "no resource of
// type 'builds'" (seen 2026-12-10 on Home Base build 2.1). So each step is tried again for up to 10 minutes.
import fs from 'node:fs'
import crypto from 'node:crypto'

const [bundleId, buildNumber, groupName = 'Public testers'] = process.argv.slice(2)
const { ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH } = process.env
const warn = (m) => console.log(`::warning::${m}`)
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const RETRY_WAIT = Number(process.env.TESTFLIGHT_RETRY_WAIT_MS ?? 30000)
const RETRY_TRIES = 20

// worth trying again: Apple not ready with the build yet (404 while it settles), rate limits, server errors
const passing = (r) => r.status === 404 || r.status === 429 || r.status >= 500
// runs call() until done(result) is true; tries again while again(result); gives back the last result
async function retry(label, call, done, again = passing) {
  let r
  for (let i = 1; i <= RETRY_TRIES; i++) {
    r = await call()
    if (done(r)) return r
    if (!again(r) || i === RETRY_TRIES) return r
    console.log(`${label}: ${r.ok ? 'not ready yet' : `${r.status} ${r.why || ''}`} (try ${i}, again in ${RETRY_WAIT / 1000} s)`)
    await sleep(RETRY_WAIT)
  }
  return r
}

const b64 = (v) => Buffer.from(typeof v === 'string' ? v : JSON.stringify(v)).toString('base64url')
function token() {
  const now = Math.floor(Date.now() / 1000)
  const head = b64({ alg: 'ES256', kid: ASC_KEY_ID, typ: 'JWT' })
  const body = b64({ iss: ASC_ISSUER_ID, iat: now, exp: now + 900, aud: 'appstoreconnect-v1' })
  const sig = crypto.sign('sha256', Buffer.from(`${head}.${body}`), { key: fs.readFileSync(ASC_KEY_PATH), dsaEncoding: 'ieee-p1363' })
  return `${head}.${body}.${sig.toString('base64url')}`
}
async function api(method, url, body) {
  const res = await fetch(`https://api.appstoreconnect.apple.com${url}`, {
    method,
    headers: { Authorization: `Bearer ${token()}`, 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  })
  const json = await res.json().catch(() => ({}))
  return { ok: res.ok, status: res.status, json, why: json.errors?.map((e) => e.detail || e.title).join('; ') ?? '' }
}

try {
  if (!bundleId || !buildNumber) throw new Error('usage: testflight-group.mjs <bundleId> <buildNumber> [group]')
  const apps = await api('GET', `/v1/apps?filter[bundleId]=${encodeURIComponent(bundleId)}`)
  const app = apps.json.data?.find((a) => a.attributes.bundleId === bundleId)
  if (!app) throw new Error(`no app with bundle ID ${bundleId} in App Store Connect (${apps.status} ${apps.why})`)

  // a build takes a few minutes to appear and finish processing
  let build = null
  for (let i = 0; i < 50; i++) {
    const r = await api('GET', `/v1/builds?filter[app]=${app.id}&filter[version]=${encodeURIComponent(buildNumber)}&sort=-uploadedDate&limit=1`)
    build = r.json.data?.[0] ?? null
    const state = build?.attributes.processingState ?? 'not listed yet'
    console.log(`Build ${buildNumber}: ${state}`)
    if (state === 'VALID') break
    if (state === 'FAILED' || state === 'INVALID') throw new Error(`Apple marked build ${buildNumber} as ${state}`)
    build = null
    await sleep(30000)
  }
  if (!build) throw new Error(`build ${buildNumber} was still processing after 25 minutes`)

  const groups = await api('GET', `/v1/apps/${app.id}/betaGroups?limit=50`)
  const group = groups.json.data?.find((g) => g.attributes.name === groupName)
  if (!group) throw new Error(`no TestFlight group called "${groupName}" (groups: ${(groups.json.data ?? []).map((g) => g.attributes.name).join(', ') || 'none'})`)

  // 409 = it is already in the group
  const add = await retry(`Adding build ${buildNumber} to "${groupName}"`,
    () => api('POST', `/v1/betaGroups/${group.id}/relationships/builds`, { data: [{ type: 'builds', id: build.id }] }),
    (r) => r.ok || r.status === 409)
  if (!add.ok && add.status !== 409) throw new Error(`couldn't add the build to "${groupName}" (${add.status} ${add.why})`)
  console.log(`Build ${buildNumber} is in the "${groupName}" group.`)

  // outside testers get a build once Apple has passed it; a later build of a version already passed usually goes
  // straight through, but it still has to be handed in. Right after processing it can still read PROCESSING here.
  const stateOf = (r) => r.json.data?.attributes.externalBuildState ?? 'unknown'
  const detail = await retry(`Reading build ${buildNumber}'s TestFlight state`,
    () => api('GET', `/v1/builds/${build.id}/buildBetaDetail`),
    (r) => r.ok && stateOf(r) !== 'PROCESSING',
    (r) => passing(r) || (r.ok && stateOf(r) === 'PROCESSING'))
  const state = detail.ok ? stateOf(detail) : `unknown (${detail.status} ${detail.why})`
  console.log(`For outside testers it is: ${state}`)
  if (state === 'READY_FOR_BETA_SUBMISSION') {
    const sub = await retry(`Sending build ${buildNumber} for the TestFlight review`,
      () => api('POST', '/v1/betaAppReviewSubmissions', { data: { type: 'betaAppReviewSubmissions', relationships: { build: { data: { type: 'builds', id: build.id } } } } }),
      (r) => r.ok)
    if (sub.ok) console.log('Sent to Apple for the TestFlight review. People on the public link get it once that passes.')
    else warn(`Build ${buildNumber} is in "${groupName}" but couldn't be sent for TestFlight review (${sub.status} ${sub.why}). Submit it in App Store Connect.`)
  } else if (!['BETA_APPROVED', 'IN_BETA_TESTING', 'READY_FOR_BETA_TESTING', 'WAITING_FOR_BETA_REVIEW', 'IN_BETA_REVIEW'].includes(state)) {
    warn(`Build ${buildNumber} is in "${groupName}", but for outside testers it is ${state}, so people on the public link may not get it. Check it in App Store Connect > TestFlight.`)
  }
} catch (e) {
  warn(`The build uploaded, but it wasn't added to the public TestFlight group: ${e.message}. Add it by hand: App Store Connect > TestFlight > ${groupName} > Builds > +.`)
}

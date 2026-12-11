# media.voico.ai: CDN in front of the `production-voico` OBS bucket

**Goal:** serve the Partner Academy videos from `https://media.voico.ai` through the
Open Telekom Cloud (T-Cloud Public) CDN. The origin is the `production-voico` OBS bucket.
Signed links must keep working: the CDN passes everything after `?` to the bucket unchanged,
and the bucket keeps checking every signature itself.

---

## Safety first: what this changes and what it does not

**Added (all new, nothing existing is edited):**

- One new CDN domain `media.voico.ai` in the OTC CDN console
- One new DNS record in IONOS: CNAME `media` (plus TXT records only if the certificate or OTC asks for them)
- One new HTTPS certificate for `media.voico.ai`

**Not touched:**

- The bucket: files, permissions (policy / ACL), CORS, static-website settings, custom domains
- The Kubernetes cluster, servers, backend and frontend code (this repo has no code that uses the bucket, so no code change is needed)
- Any existing DNS record: `voico.ai`, `www`, mail (Google MX) and all others
- Existing video links: they keep working exactly as today. The links are switched only after all tests pass, and switching back is the rollback.

**Do NOT click these, because they would break things or make private videos public:**

| Do not | Why |
|---|---|
| Turn on "private bucket" / "OBS authorization" / "origin pull authentication" for the CDN | The CDN would read the bucket with its own key, so `media.voico.ai` would give **every** video to **anyone**, with no signature needed |
| Set URL parameters to "ignore" (any variant) | After one partner opens a video, anyone could get it from the CDN without a valid link, and signed links could break |
| Turn on CDN "URL authentication / token authentication" | The CDN would reject our OBS-signed links |
| Turn on "video seek / drag-and-drop playback" | It reads and rewrites query parameters |
| Change anything in the bucket's Permissions, CORS or "Static website hosting" | Not needed; could break today's links |
| Bind a custom domain to the bucket in the OBS console | Not needed; we use the CDN console only |
| Edit or delete any existing record in IONOS, or change name servers | Website and email depend on them |

---

## Already checked (read-only, 2026-12-11)

- `voico.ai` uses IONOS name servers (`ns10xx.ui-dns.*`), so the CNAME goes in IONOS.
- `media.voico.ai` does not exist yet, and there is no wildcard `*` record, so nothing uses this name today.
- No CAA records exist, so any certificate authority (including Let's Encrypt) can issue for it.
- OTC has a CDN service (docs: <https://docs.otc.t-systems.com/content-delivery-network/umn/>).

## Fill in before starting

| Item | Value |
|---|---|
| OTC region | `eu-de` or `eu-nl`: ________ |
| Bucket address | `production-voico.obs.<region>.otc.t-systems.com` |
| How long a signed link is valid (from `Expires=` in a link) | ________ |
| CNAME address the CDN gives you (step 2) | ________ |

---

## Step 0: Before you start (read-only)

1. **OTC console:** check that **CDN** is in the service list. If it is not, stop and tell Claude.
2. **Take screenshots for "before":**
   - the bucket's *Permissions* (bucket policy, ACL) and *CORS rules*
   - the IONOS DNS record list for `voico.ai`
3. **Get one signed link that works today**, plus one that has already expired if possible.
   Check its form:
   - `https://production-voico.obs.<region>.otc.t-systems.com/<file>?...` (bucket in the host) is the expected form.
   - If the bucket name is in the path instead (`https://obs.<region>.otc.t-systems.com/production-voico/<file>?...`), tell Claude before continuing, because the link switch works differently.

## Step 1: HTTPS certificate for `media.voico.ai`

Pick one:

- **A. Let's Encrypt (free, valid 90 days).** On your computer:

  ```bash
  certbot certonly --manual --preferred-challenges dns -d media.voico.ai --config-dir ~/le-media --work-dir ~/le-media --logs-dir ~/le-media
  ```

  certbot shows a TXT value. In IONOS add **TXT** with host name `_acme-challenge.media` and that value. Wait 5 to 10 minutes, then press Enter.
  The result is in `~/le-media/live/media.voico.ai/`: `fullchain.pem` (certificate) and `privkey.pem` (private key).
  **Set a calendar reminder for day 60** to renew and upload again. If it expires, the videos stop loading.
- **B. A 1-year certificate** (paid, or included in the IONOS package). Less maintenance.

Never paste the private key into chat or email. It only goes into the OTC console upload field.

## Step 2: Add the CDN domain (OTC console → CDN → Domains → Add domain)

The names in the console may differ slightly. If one is unclear, send a screenshot to Claude.

| Setting | Value | Why |
|---|---|---|
| Domain name | `media.voico.ai` | the new address |
| Service type | Video on demand (or "File download") | large video files |
| Service area | outside mainland China / Europe / global *without* mainland China | mainland China needs a Chinese ICP licence |
| Origin type | **OBS bucket domain name** (not "static website", not IP) | our bucket is the source |
| Origin | `production-voico.obs.<region>.otc.t-systems.com` | |
| Origin protocol | **HTTPS** | CDN to bucket traffic is encrypted too |
| Origin host / Host header | **the bucket address** (usually the default for OBS) | the bucket must see its own name, or links fail |
| Private bucket / OBS authorization | **No / Off** | see the safety table |

After saving, the console shows a **CNAME address** for the domain. Write it down in the table above.

## Step 3: Domain settings

- **HTTPS:** upload `fullchain.pem` and `privkey.pem` (or certificate B). Turn on **force redirect HTTP → HTTPS** (301). Minimum TLS 1.2. HTTP/2 can be on.
- **Cache → URL parameters:** **Do not ignore** (keep all parameters) for all files.
- **Cache rules:** one rule for all files, with a cache time **no longer than the link validity**. If you're unsure, use **1 hour**.
- **Range requests / origin range:** **On** (needed for jumping inside a video).
- **Leave everything else at default and off:** URL/token authentication, referer/IP/user-agent lists, video seek, origin URL rewrite, compression.

## Step 4: Test BEFORE touching DNS

On your computer, from this folder:

```bash
CDN_CNAME='<cname from step 2>' ./check-media-cdn.sh '<signed link that works>' '<expired link>'
```

Every line must say **PASS**, and the last line must say "ALL CHECKS PASSED". If anything says FAIL, stop and send the output to Claude. The output hides the signatures.
If it can't connect at all before DNS exists, that's OK: continue with step 5. Nobody uses `media.voico.ai` yet, so testing after DNS is still safe.

## Step 5: IONOS: add the CNAME

IONOS → *Domains & SSL* → `voico.ai` → *DNS* → *Add record* → **CNAME**

| Field | Value |
|---|---|
| Host name | `media` |
| Points to | `<cname from step 2>` |
| TTL | 1 hour (or the smallest offered) |

Only **add**. If IONOS warns that it will replace or delete another record, cancel and tell Claude.
If the OTC console asked you to verify domain ownership, also add the TXT record it shows.

## Step 6: Test with real DNS

Wait about 10 minutes, then:

```bash
./check-media-cdn.sh '<signed link that works>' '<expired link>'
```

Optionally add the CORS check with the page that plays the videos:

```bash
PAGE_ORIGIN='https://<academy site>' ./check-media-cdn.sh '<signed link that works>'
```

Then open one switched link in a browser and play the video, including jumping forward.

## Step 7: Tell the colleague

> Hi, media.voico.ai is live with HTTPS, in front of production-voico.
> To switch a link, replace only the start `https://production-voico.obs.<region>.otc.t-systems.com`
> with `https://media.voico.ai`. Keep the path and everything after `?` exactly as it is.
> Signatures are still checked by the bucket: unsigned, changed or expired links are refused.
> The old links keep working, so you can switch step by step.
> Tested: playback, jumping in the video, http→https redirect, and refusal of unsigned, changed and expired links.

---

## Rollback (if anything looks wrong)

1. Point the links back to the bucket address. The old links were never changed, so they still work.
2. IONOS: delete the CNAME `media` (and any TXT records added for it).
3. OTC CDN: disable or delete the `media.voico.ai` domain.

Nothing else was changed, so there is nothing else to restore.

## Costs and upkeep

- The CDN bills traffic per GB, and OBS still bills origin traffic. Each signed link is unique, so most views still go to the bucket. Expect roughly today's OBS cost plus the CDN traffic. Check the bill after the first week.
- With Let's Encrypt: renew and upload the certificate before day 90 (reminder at day 60).

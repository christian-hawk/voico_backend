# Handoff: media.voico.ai CDN (from the cloud session of 2026-12-11)

Open this in a Claude Code session **on Saman's PC** (Claude desktop app + Claude in Chrome),
so Claude can use Chrome with the existing OTC and IONOS logins.

---

## 1. What was asked

Message from a colleague to Saman:

> hey Saman, can you set up media.voico.ai as a CDN in front of the production-voico OBS bucket
> with HTTPS? It has to pass the query string through as is because the Partner Academy videos use
> signed links. Also, please add the CNAME in IONOS and tell me when it's ready so I switch the links.

In simple words:

- Today the Partner Academy videos are in the OTC OBS bucket `production-voico`, and the links point straight at the bucket.
- Wanted: `https://media.voico.ai` as a CDN (fast copies near viewers) in front of that bucket, with a valid HTTPS certificate.
- The links are signed: after `?` they carry `AccessKeyId / Expires / Signature`. The CDN must forward that part
  **unchanged**, so the bucket can still check every link. Without it the video won't play. If the CDN ignores it, the videos become public.
- Add a CNAME `media` in IONOS DNS pointing to the CDN, then tell the colleague so he can switch the links.

Saman's condition: **nothing existing may break**, including business logic, servers and settings.

## 2. What was done in the cloud session

**Checked (read-only):**

- DNS: `voico.ai` uses IONOS name servers (`ns10xx.ui-dns.*`). `media.voico.ai` does **not** exist yet, there's no wildcard `*`
  record and no CAA records. The website (`voico.ai` A record) and Google mail (MX) are not touched by this work.
- Repo `voico_backend`: no code uses the bucket, the videos or media.voico.ai. There's no Dockerfile, CI or deploy config.
  **No code change is needed.**
- OTC has a CDN service (docs: https://docs.otc.t-systems.com/content-delivery-network/umn/).
  The exact console labels could **not** be confirmed, because the docs site blocks automated readers.

**Created** (on branch `claude/admiring-hopper-eqkm60`, folder `infra/media-cdn/`):

- `README.md`: the step-by-step guide (certificate, CDN settings, test, IONOS CNAME, rollback, costs).
- `check-media-cdn.sh`: a read-only test script (small GET requests only, signatures hidden in the output). It checks:
  - old links still work
  - HTTPS is valid and http redirects to https
  - the signed link plays and is the same file
  - jumping inside the video works
  - the video is **refused** with no signature, an unrelated query, a changed signature or an expired link
  
  It was tested against a local mock. With a correct CDN, all checks PASS. With a CDN that ignores the query string,
  4 checks FAIL with "THE VIDEO IS PUBLIC".
- This file.

**Not done (no access from the cloud):**

- Nothing was created or changed in OTC (CDN, OBS), IONOS or the Kubernetes cluster.
- The kubeconfig (`voico-kubeconfig_1.json`) was **not used**. The cloud session's network can't do client-certificate
  logins on port 5443, and the cluster isn't needed for this task anyway: the CDN, the bucket and DNS are outside Kubernetes.

**Other changes and notes:**

- At Saman's request, the cloud environment "Default" was set to **unrestricted network access**.
  Set it back to "limited" later if it's no longer needed.
- The kubeconfig contains a private key with full access to the production cluster, and it was uploaded to the cloud chat.
  Ask whoever manages OTC whether to replace that certificate.

## 3. Still unknown (find out first)

| Item | Where to find it |
|---|---|
| Region (`eu-de` / `eu-nl`) and bucket domain name | OTC console → OBS → `production-voico` → Overview |
| Link format and validity | one real signed link: bucket in the host (`production-voico.obs.<region>.otc.t-systems.com/...`) or in the path? The `Expires=` value shows how long links stay valid |
| Is "CDN" available in our OTC account? | OTC console service list |
| Certificate | free Let's Encrypt (renew every 90 days) or a 1-year certificate. Saman decides |

## 4. Next steps (in the new session on the PC)

Follow `infra/media-cdn/README.md`. In short:

1. **Step 0 (read-only):** in Chrome, open the OTC console and IONOS. Note the region and bucket domain, take "before"
   screenshots of the bucket permissions and CORS and of the IONOS DNS list, and check that CDN exists.
2. **Step 1:** get the certificate for `media.voico.ai`. The private key never goes into chat.
3. **Steps 2–3:** add the CDN domain `media.voico.ai` in the OTC CDN console with these settings:
   - origin = OBS bucket domain
   - origin protocol HTTPS
   - origin host = the bucket address
   - private bucket / OBS authorization **off**
   - URL parameters **do not ignore**
   - cache time ≤ link validity (else 1 h)
   - range requests **on**
   - force HTTPS
   - everything else default and off
4. **Step 4:** run `CDN_CNAME=<cdn cname> ./check-media-cdn.sh '<signed link>' '<expired link>'` **before** DNS.
5. **Step 5:** IONOS: **add** CNAME `media` → the CDN cname. Only add; never edit or delete existing records.
6. **Step 6:** run `./check-media-cdn.sh ...` again with real DNS, and play one video in the browser.
7. **Step 7:** send the colleague the ready message in README step 7 (only swap the host part of the links).

## 5. Rules for the next session

- **Ask Saman before every change** in OTC or IONOS: say what will be clicked and where.
- Only **add** new things. Don't edit or delete anything existing: bucket settings, DNS records, the cluster or code.
- Never turn on CDN private-bucket access / OBS authorization, URL/token authentication, "ignore URL parameters" or video seek.
- Never paste private keys, access keys or full signed links into chat or files.
- Tell the colleague it's ready only when the test script says **ALL CHECKS PASSED**.
- Rollback: point the links back to the bucket, delete the `media` CNAME, and disable the CDN domain.

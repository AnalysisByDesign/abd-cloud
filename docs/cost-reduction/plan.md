# AWS cost reduction: plan (Phase 2)

Based on [findings.md](findings.md) (12 Dec 2026). **Approved by Dave on 14 Dec 2026. Not started: nothing below has been done yet.**

## Ground rules for every step

- **One step, one branch, one PR.** Branch names are given per step. Templates go in `abd-cloud`, values in `abd-cloud-params`, and shared code in `abd-cloud-modules`. A step that touches several repos gets one PR in each, cross-linked.
- **Claude plans, Dave applies.** Each PR includes a summary of `aws-vault exec abd_global -- ./tf-run.sh <path> plan`. Dave runs every `apply`, and every CLI call that changes anything. No `-auto-approve`.
- **One at a time.** Don't start the next step until the last one has been applied and its test has passed.
- **Read the plan for the danger signs:** any `-/+` (replace) or `-` (destroy) on a resource the step doesn't name means stop and look again.
- **Rollback is written before the change.** For Terraform steps it is "revert the PR and apply". Where that doesn't fully undo the change, the step says what else is needed. Steps that delete something get a safety net first: Recycle Bin for AMIs and snapshots, the 30-day window for KMS keys, a saved config for the CloudTrail trail.

## Order at a glance

Ordered least disruptive first. Steps 1 to 7 don't touch any request path.

| # | Step | Disruption | Saving/month | Undo |
|---|---|---|---|---|
| 1 | Safety nets: Recycle Bin rules, save the `abd-default` trail config | none | $0 | revert |
| 2 | Delete the broken `abd-default` CloudTrail trail | none | $3.50 to $4 | recreate from saved config |
| 3 | KMS: make the deletion window 30 days in the S3 module | none (in-place) | $0 | revert |
| 4 | KMS: move 5 empty or unused buckets to SSE-S3, schedule 7 keys for deletion | none | about $7 | `cancel-key-deletion` within 30 days |
| 5 | AMI and snapshot clean-up (Dave), prune after every Packer build | none | about $5 | Recycle Bin, 7 days |
| 6 | Delete unused hosted zones and dead records | none (not delegated) | about $4.50 | recreate the zone |
| 7 | WAF: cut the shared ACL to the 11 rules Tulox and WordPress need, per-group mode in the template | none (count only) | $1 to $3 until 31 Jan | revert tfvars |
| 8 | Turn off EC2 detailed monitoring | low (new LT version) | about $4.40 | revert |
| 9 | WAF: move to blocking in three waves (required, not optional) | medium (can block real users) | $0 (protection) | one group back to count, minutes |
| 10 | Optional: wp-cron every 15 min; narrower S3 data-event selector | low | $1.60 to $2.10 | revert |
| 11 | Workstream 1: CloudFront PAYG + VPC origin + internal ALB for WordPress | high (traffic moves) | -$19 during the overlap | per sub-step, DNS back in 60 s |
| 12 | After Tulox moves: remove the public ALB and the regional web ACL | high | about $11 (+$19 overlap ends) | recreate from Terraform |

**Total from changes:** about $39 to $42/month, plus about $17/month from the WAF repricing on 1 Feb 2027, which happens anyway.

---

## Step 1: Safety nets

**Branch:** `feat/cost-recycle-bin` (abd-cloud)

**Changes:**
- `tf-templates/account`: add an `aws_rbin_rule` for `EBS_SNAPSHOT` and one for `EC2_IMAGE`. Retention 7 days, matching all resources (`resource_tags` left out), gated by `enable_recycle_bin` (default `false`, so other users see no change). Set it to `true` in `abd-global/account_config.tfvars` and `abd-wordpress/account_config.tfvars`.
- Save the full `abd-default` trail config (`get-trail`, `get-event-selectors`, `get-insight-selectors`, tags) as JSON in `docs/cost-reduction/evidence/abd-default-trail.json`. These are read-only calls, made by Claude.

**Plan expectation:** `+ create` of two `aws_rbin_rule` resources per account, and nothing else. The `account` template is shared by both accounts and has a lot in it, so read the plan in full.

**Test:** `aws rbin list-rules --resource-type EBS_SNAPSHOT` in each account shows the rule.

**Rollback:** set the flag to `false`, or revert, then apply. Anything already in the Recycle Bin stays there until its retention ends.

**Saving:** $0. Deleted snapshots in the bin are billed for the 7 days.

## Step 2: Delete the `abd-default` trail

**Branch:** none for the action. `docs/cost-trail-cleanup` for the evidence JSON and a short note.

**Change:** Dave runs `aws-vault exec abd_global -- aws cloudtrail delete-trail --name abd-default --region eu-west-1`. It isn't in Terraform, so importing it just to destroy it would be throwaway work.

**Why it's safe:** it has failed every delivery since 5 Apr 2019 (`NoSuchBucket`). `global-abd-cloudtrail` records the same management and data events and delivers normally.

**Test:** `describe-trails` lists only `global-abd-cloudtrail`, and `global-abd-cloudtrail` still shows `LatestDeliveryTime` advancing. Over the next few days, Cost Explorer shows `PaidEventsRecorded` falling to about 0.

**Rollback:** `aws cloudtrail create-trail` and `put-event-selectors` from the saved JSON. There's no data to lose, because it never delivered.

**Saving:** $3.50 to $4.

## Step 3: KMS deletion window to 30 days

**Branch:** `feat/aws-s3-kms-deletion-window` (abd-cloud-modules)

**Change:** in `abd-cloud-modules/storage/aws-s3/main.tf:159`, replace the hardcoded `deletion_window_in_days = 10` with `var.kms_deletion_window_in_days` (default 30, validated as 7 to 30).

**Why first:** Terraform destroys a key with the window recorded in state. Without this step, step 4 would schedule deletion with 10 days.

**Plan expectation, on each target with a module key:** `~ update in-place` of `deletion_window_in_days` from 10 to 30 only. The targets are:
- `abd-global/account-global/cloudtrail`
- `abd-global/account-global/s3/access-log`
- `abd-global/account-global/s3/lambda`
- `abd-wordpress/account-global/s3/lambda`
- `abd-wordpress/wordpress-vpc/storage/s3.training`
- `abd-wordpress/wordpress-vpc/storage/s3.wordpress` (the key we keep; the change is harmless)

Plan the rest of the S3 targets too, to show "no changes".

**Test:** `aws kms describe-key` doesn't show the window. The proof is in state: `tf-run.sh <path> state show 'module...aws_kms_key.bucket[0]'` shows 30.

**Rollback:** revert and apply. Nothing else depends on it.

**Saving:** $0. This step makes step 4 safe.

## Step 4: KMS keys to deletion

**Branches:** `feat/cloudtrail-sse-algorithm` (abd-cloud, template variable) and `chore/kms-unused-bucket-keys` (abd-cloud-params)

**Changes, in this order, one apply at a time:**
1. Set `s3_sse_algorithm = "AES256"` in the tfvars for the 4 empty buckets. Each plan should show an in-place SSE update and `- destroy aws_kms_key.bucket[0]` (plus its alias if present).
   - `abd-global/account-global/s3/access-log`, key `e833ffe7`
   - `abd-global/account-global/s3/lambda`, key `46432e67`
   - `abd-wordpress/account-global/s3/lambda`, key `b6e2b367`
   - `abd-wordpress/wordpress-vpc/storage/s3.training`, key `31d4aaa2`
2. In `tf-templates/management/cloudtrail/s3-bucket.tf`, add an `s3_sse_algorithm` variable (default `aws:kms`, so nothing else changes) and pass it to the module. Set it to `AES256` for `abd-global/account-global/cloudtrail`.
   - This destroys key `156a191c` and leaves `ee390d0d` alone.
   - The trails keep encrypting with `ee390d0d`, because `kms_key_id` on the trail overrides the bucket default.
   - **Stop if the plan touches `aws_cloudtrail` or `ee390d0d`.**
3. Dave runs `aws kms schedule-key-deletion --pending-window-in-days 30` for the 2 keys that aren't in Terraform: `b023061e` in eu-west-1 and `8134a4b3` (`Abscientia`) in us-east-1.

**Why it's safe:** all 7 keys have had 0 KMS events in 90 days, have no grants and no "last used" since tracking began (23 Apr 2026). Their buckets are empty, missing, or (for the CloudTrail bucket) every sampled object uses `ee390d0d`. Findings 3 has the evidence per key.

**Test:**
- `describe-key` shows `PendingDeletion` with a date 30 days out.
- CloudTrail is still delivering (`get-trail-status`).
- The nightly `abd-wordpress-html` archive upload still succeeds. That bucket keeps `bb72ad25`.
- Optional alarm: a CloudTrail metric filter on KMS calls that fail with `KMSInvalidStateException` catches any late user during the 30 days.

**Rollback (within 30 days):**
1. `aws kms cancel-key-deletion`, then `aws kms enable-key`.
2. Revert the tfvars or template, and `terraform import` the key back into state before applying, because it has left state.

**Saving:** about $7 once the keys are deleted (mid January 2027). Up to $3 more if the AmG Prod keys turn out unused. Dave will check that account.

## Step 5: AMIs and snapshots

**Branch:** `feat/prune-after-build` (abd-cloud-packer)

**Changes:**
- **Dave's clean-up**, after step 1 so the Recycle Bin is in place:
  - `make prune BUILD=wp-stack-ami KEEP=3 DELETE=yes` in the management account. That deregisters the 6 unused `abd-wp-php83` AMIs and deletes their snapshots, keeping `ami-0869aced36f358cf0` (in use) and the two newest rollbacks.
  - Then `aws ec2 delete-snapshot` for the 7 orphaned management snapshots and the 5 abd_wordpress orphans listed in findings 4.3.
  - **Don't touch `ami-065a1e0437ee0d276`**: the Batch image fleet uses it.
- **Packer:** have `make build` run `prune ... KEEP=3 DELETE=yes` after a build succeeds, for builds that have a prune pattern. Also add `deprecate_at` (90 days) to the sources.
- **Optional (abd-cloud):** in the launch-template module set `update_default_version = true`, so the LT default no longer points at a deleted AMI (v30).

**Test:**
- `describe-images --owners self` shows 4 AMIs.
- `describe-snapshots --owner-ids self` shows only their snapshots.
- The ASG's instance refresh on the next scheduled run still launches from v74.

**Rollback:** `aws rbin list-resources`, then `restore-image-from-recycle-bin` or `restore-snapshot-from-recycle-bin`, within 7 days.

**Saving:** about $5.

## Step 6: Unused hosted zones and dead records

**Branch:** `chore/unused-dns` (abd-cloud-params)

**Changes:**
- **Management**: Dave deletes 7 zones that aren't delegated and had no queries in 30 days. They're click-ops, not in Terraform.
  - `analysemygolf.com`, `analysemygolf.co.uk`, `analysemygolf.net`
  - `analyzemygolf.com`, `analyzemygolf.co.uk`, `analyzemygolf.net`
  - `abyd.it`

  First empty each zone of everything except NS and SOA, and save each one's records with `list-resource-record-sets` into `docs/cost-reduction/evidence/`. **If AmG is coming back, keep the zones of the two domains that are still registered** (`analysemygolf.com`, `.co.uk`).
- **abd_wordpress**: remove the `rixinteriors.co.uk` zone through its hosted-sites params (delegated to IONOS, so it isn't live). Do `abd.training` only after Dave confirms the Cloudflare origin no longer needs the ALB cert.
- **abd-wp.uk**: delete the 11 dead old-host records that only reach the 404.
- **Not yet:** the management `analysisbydesign.co.uk` apex and its `global-abd.` and `services.` subzones. `common/delegate-subdomain.tf` looks them up, so fix the `acct_apex` handling first (a separate piece of work).

**Test:**
- `dig` on each live site (the abd_wordpress zones) still resolves.
- `dig NS` for the deleted zones still shows IONOS or Cloudflare, as before.

**Rollback:** recreate the zone and replay the saved records. A new zone gets new name servers, but none of these zones is delegated, so nothing breaks.

**Saving:** about $4.50.

## Step 7: WAF, cut the shared ACL to the rules it needs

The regional ACL `abd-wordpress-alb` protects **both Tulox and the WordPress sites**, so every rule below was checked against both: 554k requests of logs (30 Nov to 12 Dec), with Tulox's application paths looked at separately (`/admin`, `/livewire-*`, `/broadcasting/auth`, Reverb websockets on `/app/*`, imagery callbacks on `/api/internal/imagery/*`, the `go.` Sentry uptime checks).

**Branches:** `feat/waf-per-group-mode` (abd-cloud), then `chore/waf-rule-set` (abd-cloud-params)

**Template change (abd-cloud, `tf-templates/security/waf`):**
- Add `mode = optional(string)` to each `managed_rule_groups` entry. `override_action` uses `coalesce(group.mode, var.managed_rules_mode)`, so existing params behave as today.
- Allow `"count"` or `"enforce"` only (validation block).
- No other template change. Regex is fine on a regional ACL, so the two xmlrpc rules stay as they are.

**Rule set after this step (11 rules, 1,361 WCU, checked with `wafv2 check-capacity` on 14 Dec):**

| Pri | Rule | WCU | Keep because | Tulox | WordPress |
|---|---|---|---|---|---|
| 0 | allow-trusted-ips | 1 | Dave's home IP skips everything, so editing never trips a rule | yes | yes |
| 1 | block-ip-list | 1 | the emergency switch: add an IP and apply. Empty today | yes | yes |
| 3 | allow-jetpack-xmlrpc | 26 | **needed once WordPressRuleSet blocks**: that group blocks `xmlrpc.php`, so Jetpack must be allowed before it | n/a | Jetpack sites |
| 4 | block-xmlrpc | 12 | about 35k password-spraying requests a week. Already blocking | n/a | yes |
| 5 | rate-limit-logins | 16 | `wp-login.php` and Tulox `/login`. 4,816 requests over the limit in 12 days, all brute force | yes | yes |
| 10 | AmazonIpReputationList | 25 | largest unique catch (47k), no false positives on app paths | yes | yes |
| 12 | KnownBadInputsRuleSet | 200 | `.env`/`.aws` probes, Host: localhost, Log4J and React RCE probes. Only 338 unique, so this is **the first to cut** if you want fewer | yes | yes |
| 13 | CommonRuleSet | 700 | NoUserAgent, bad extensions (`laravel.log`, `.bak`), LFI, SSRF probes (16k unique) | yes | yes |
| 14 | SQLiRuleSet | 200 | WordPress plugin SQLi scans (999 unique) | Laravel uses bound queries, low value | yes |
| 15 | PHPRuleSet | 100 | both apps are PHP. Caught real Livewire RCE probes on Tulox tenants | yes | yes |
| 16 | WordPressRuleSet | 100 | `wlwmanifest`, exploitable WordPress paths (1,595 unique). Some probes hit Tulox hosts too, harmlessly | harmless | yes |

**Removed:**
- **LinuxRuleSet** (200 WCU): its matches are `/.env` style probes for files that don't exist, mostly also caught by CommonRuleSet, KnownBadInputs or IP reputation.
- **UnixRuleSet** (100 WCU): 70% of what only it catches is a router exploit (`/boaform/...`). Neither app passes input to a shell.
- **AnonymousIpList** (50 WCU): its useful part (Tor/VPN on `wp-login.php`, 929 requests) is small, and the rate limit covers brute force. Its `HostingProviderIPList` rule matches Stripe, Sentry and Tulox's own GPU workers, so it could never block anyway. Keeping it would also block real VPN and iCloud Private Relay customers ordering through Tulox.
- The `block-sensitive-paths` rule from the first draft of this plan is **dropped**: the files it guards don't exist, and the groups above already catch most of those probes.

**Overrides that stay in count, with the reason:**
- CommonRuleSet `SizeRestrictions_BODY`: **permanent.** The ALB WAF reads only 8 KB of a body. Tulox imagery callbacks (472 in 12 days, Python-urllib from AWS), media uploads and block-editor saves are all bigger.
- CommonRuleSet `CrossSiteScripting_BODY`: until editors other than Dave have been seen. WordPress posts contain HTML.
- CommonRuleSet `UserAgent_BadBots_HEADER`: it flags **AhrefsBot**. **Permanent (Dave, 14 Dec 2026):** Ahrefs stays allowed to crawl, which keeps its SEO data available for the Tulox online presence reviews.
- SQLiRuleSet `SQLiExtendedPatterns_BODY`: 108 hits on `/wp-json/batch/v1`, which the block editor also uses.

**Why it's safe:** every group is in count today, and so is the rate limit, so removing three groups changes no request's outcome.

**Plan expectation:** an in-place update of `aws_wafv2_web_acl.this` only, three managed rule blocks removed, plus the new overrides. Nothing replaced.

**Test:** `get-web-acl` shows capacity 1,361 and 11 rules. The ALB 4xx and 5xx rates don't change.

**Rollback:** revert the params PR and apply. The template change is inert on its own.

**Saving:** $3/month in rule fees (three fewer) plus the WCU surcharge, until 31 Jan 2027. From 1 Feb the price is per ACL and per request, so after that this step is about protection and clarity, not cost.

## Step 8: Turn off EC2 detailed monitoring

**Branch:** `feat/launch-template-monitoring-var` (abd-cloud-modules)

**Change:** in `abd-cloud-modules/compute/launch-template/main.tf:55`, replace the hardcoded `monitoring { enabled = true }` with `var.detailed_monitoring` (default `false`).

**Why it's safe:** the only EC2 alarms use `StatusCheckFailed`, which is published every minute free of charge. Basic monitoring keeps the CPU and network metrics, at 5-minute resolution.

**Plan expectation:** a new launch template version for:
- the NAT ASG
- the ECS hosts ASG
- the Tulox ASG

**Check whether each ASG rolls its instances on a new LT version** (instance refresh triggers, `scheduled-refresh.tf`). If any would roll right away, apply that one in a quiet window. The NAT is replaced weekly anyway, so let the Tuesday refresh pick it up.

**Test:** `describe-instances` shows `Monitoring.State = disabled` on the new instances. The alarms are still `OK`, not `INSUFFICIENT_DATA`. If an alarm uses a 1-minute period on a detailed metric, change it to 300 s in the same PR.

**Rollback:** set the variable to `true` and apply.

**Saving:** about $4.40.

## Step 9: WAF, move to blocking

Required: today the ACL blocks only `xmlrpc.php`, so we pay for monitoring, not protection. Tulox stays behind this ACL until it moves, so do this now on the regional ACL. Don't wait for CloudFront.

**Branches:** one params PR per wave, `feat/waf-enforce-wave-1` to `-3` (abd-cloud-params). Each changes only `mode` values and `rate_limit_action` in `wordpress-vpc/waf/waf_config.tfvars`.

**Waves, quietest first, at least 3 days apart:**

| Wave | Set to block | Matched in 12 days (groups overlap) | False positives seen |
|---|---|---|---|
| 1 | `rate-limit-logins`, `AmazonIpReputationList`, `WordPressRuleSet` | about 86k | none on app paths. The 9 IP-reputation hits on `analysisbydesign.co.uk/wp-login.php` with a Pixel 7a user agent are a bot: a Dutch hosting IP doing GET then POST on the login page, and Dave has no Android phone (checked 14 Dec). The Samsung SM-X230 kiosk tablet (about 111k requests, mostly from 84.9.99.78 plus mobile-data IPs) matched no rule at all |
| 2 | `KnownBadInputsRuleSet`, `PHPRuleSet` | about 27k | none. The 3 PHP hits on Tulox `/livewire-*/update` were python-requests RCE probes |
| 3 | `CommonRuleSet`, `SQLiRuleSet` (with the step 7 overrides still in count) | about 28k | AhrefsBot only, kept in count permanently by its override |

After wave 3, set `managed_rules_mode = "enforce"` and drop the per-group `mode` lines, so new groups default to blocking. Then review the remaining count overrides after a month of logs.

**Before each wave:** read the last 3 days of WAF logs for requests the wave's rules match on Tulox app paths and logged-in WordPress paths (same script as in the findings). Stop if anything legitimate appears.

**Test after each wave (same day):**
- **Tulox:**
  - log in
  - open `/admin`
  - place a test order through to Stripe
  - in the Stripe dashboard, send a test webhook and check it is delivered (no Stripe webhook calls appear in the 12 days of logs, so this path is **unproven**)
  - check that the kiosk/live screen stays connected (Reverb)
  - check that an imagery job completes
- **WordPress:**
  - log in to wp-admin on two sites (not from the trusted IP)
  - save a post in the block editor
  - upload an image
  - post a comment
  - run Jetpack's connection test on amyegillin.uk and daverix.ai
- **Metrics:** `BlockedRequests` per rule in CloudWatch, plus the ALB 4xx rate per host for 48 hours.

**Rollback:**
- Set that group's `mode` back to `"count"` (or `rate_limit_action = "count"`) and apply. That takes about a minute.
- In an emergency, change the group to count in the console first, then bring Terraform back in line.
- Stripe retries failed webhooks for 3 days, so a blocked webhook can be replayed from the dashboard once it is fixed.

**Saving:** $0. Blocked brute-force and scanner traffic no longer reaches PHP. After step 11, blocked requests on CloudFront aren't billed as CloudFront requests either.

**Carries forward:** the step 11 CloudFront ACL uses this same rule set. Per the brief, it starts in count there, but a week should be enough, because this step will already have proved it.

## Step 10: Optional small items

1. **wp-cron every 15 minutes instead of every 5** (`svc.*` scheduled task), cutting `aws/ssm` decrypts by two-thirds. Saves about $1.10.
   - Check first that no site relies on 5-minute cron. Scheduled posts would publish up to 15 minutes late.
   - Rollback: revert.
2. **Narrower S3 data-event selector** on `tf-templates/management/cloudtrail`:
   - Make the selector a variable, using `advanced_event_selector` to exclude `abd-archive` and the trail's own bucket.
   - The default stays as it is today, so the abd_wordpress trail is unchanged unless set.
   - Saves $0.50 to $1. Rollback: revert.

## Step 11: Workstream 1, CloudFront for WordPress

**Gate:** Dave confirms when Tulox moves. If it's within about a month, start now. If it's later, the overlap costs about $19/month for the extra ALB until Tulox leaves. Do it then, or accept that cost for the security and caching gains.

**Design:**
- PAYG, no flat-rate plan.
- **One** distribution for all the WordPress hosts. Each distribution is a separately billed WAF resource from Feb 2027.
- **One** CLOUDFRONT-scope web ACL with the rule set from findings 5.4.
- A VPC origin, over HTTPS, to a new internal ALB in the empty `pvt-web` a/b/c subnets.
- Tulox, `mortgage.daverix.ai` and the four demo redirect domains stay on the public ALB.

**New template:** `tf-templates/network/cloudfront` (name to be agreed). It has:
- an `aws.us_east_1` provider alias, with the same `assume_role` as `common/providers.tf`
- the us-east-1 certificate, via `ssl-certs` with `certificate_region = "us-east-1"`
- the CloudFront web ACL and its logging
- the VPC origin, cache and origin request policies, and the distribution

New params go under `abd-wordpress/wordpress-vpc/`, with a row in `sequence/prod.csv` and **a job in `terraform-apply.yml`**. That workflow is disabled, but the convention stands.

Each sub-step below is its own PR:

| Sub-step | Change | Traffic impact | Test | Rollback |
|---|---|---|---|---|
| 11.0 | ACM "domain names per certificate" quota to 25 in us-east-1 (Service Quotas). Explicit `mortgage.daverix.ai` alias to the **public** ALB in the daverix.ai params, so it stops depending on `*.daverix.ai`. Delete the expired us-east-1 cert | none | `dig mortgage.daverix.ai` still resolves to the ALB | remove the record |
| 11.1 | Internal ALB (`abd-cloud-modules/compute/alb` with `internal = true`, deletion protection on) in `pvt-web`. Its SG allows 443 from `pl-4fa04526`. HTTPS listener with the same SNI certs, default 404, daverix.uk redirect rule. ECS hosts SG gets ingress from the new ALB SG | none (old ALB untouched) | targets healthy on the new TGs | destroy the new ALB |
| 11.2 | `compute/ecs-service` takes a **list** of ALBs. Each WordPress service registers a second TG and rule on the internal ALB. One service per apply, starting with blacklit-uk | rolling deploy of that service | the plan says `~ update in-place`, **never `-/+`**. The service stays steady and both TGs are healthy | revert. Another rolling deploy |
| 11.3 | us-east-1 cert, CloudFront web ACL (managed groups in count, xmlrpc in block), VPC origin (https-only, TLSv1.2), distribution | none (no DNS yet) | `curl --resolve <host>:443:<cf-ip>` for each site: home page, static asset `x-cache` Miss then Hit, wp-admin login never a Hit, a comment, Jetpack xmlrpc, daverix.uk redirect, unknown host 404, client IP in the container logs | destroy |
| 11.4 | DNS cutover **one site at a time**, apex alias to the distribution. Order: blacklit, amyegillin, oranjj, analysisbydesign, baltihot, daverix.ai, then daverix.uk | that site | re-run the 11.3 checks on the real name. Watch the 5xx rate and WAF counts for a day before the next site | point the alias back at the public ALB, effective within 60 s |
| 11.5 | Once the WordPress TG request counts on the public ALB are about 0 for a few days: remove the old TGs and rules from `ecs-service`, and detach the WordPress certs from the public listener | rolling deploy | the public ALB serves only Tulox | revert |
| 11.6 | Enforce the CloudFront ACL groups in the step 9 order | as step 9 | as step 9 | as step 9 |

**Saving:** negative until step 12, by about $19/month for the second ALB. Workstream 1 still pays off in other ways: the origin is hidden from the internet, real client IPs are kept, static assets are cached at the edge, the WAF inspects up to 64 KB of each request body, and data out moves under CloudFront's 1 TB free allowance before the ALB's 100 GB free tier runs out.

## Step 12: After Tulox moves

1. Destroy the public ALB (`app.wordpress`, `enable_load_balancer = false`). Its 3 public IPs go with it.
2. Destroy the regional web ACL (`wordpress-vpc/waf`).
3. Remove the Tulox DNS records and the ALB access-log prefix.
4. Update `sequence/prod.csv`.

Before destroying, confirm that the public ALB's `RequestCount` is about 0 for a week.

**Reserved Instances:** both t4g.medium RIs run until 2029. Size the ECS hosts so they use the 2 normalised units Tulox frees, for example 2 × t4g.medium instead of 2 × t4g.small, rather than leaving them unused.

**Rollback:** the Terraform for both resources stays in the repo, so revert and apply recreates them. DNS for Tulox would then need repointing.

**Saving:** about $11 (IPv4) and the $19 overlap ends. That leaves the internal ALB (about $19) and WAF at $7.30 plus requests.

---

## Not cost, but worth doing (from the research)

- Alarm when the weekly NAT instance refresh fails. Today nothing alerts on it.
- Set the launch template's default version to the current one (step 5, optional).
- `abort_incomplete_multipart_upload { days_after_initiation = 7 }` in the storage/object template (23 incomplete uploads from 2020 in `abd-wordpress-html`).
- Move the roughly 30 Terraform 0.11 state files from 2019/20 under a `legacy/` prefix in `abd-tf-state`.
- Fix `acct_apex` so `delegate-subdomain.tf` writes to the live `analysisbydesign.co.uk` zone in abd_wordpress. Today the delegations it writes can't be reached.
- The `waf-log` bucket's Glacier transition never runs, because its objects are below the 128 KB minimum. Replace it with a plain expiry.

## Dave's own items

- Check the AmG Prod, AmG Dev and abd-training accounts. Empty them rather than close them if AmG might come back, and delete the 3 AmG Prod KMS keys with a 30-day window.
- Check the `abd-archive` Hyper Backup rotation (Synology). It grows by about $3/month every month.
- Decide whether to renew `analysemygolf.com` and `.co.uk`.
- Confirm the Tulox move date, which is the gate for step 11.

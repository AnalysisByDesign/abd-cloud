# AWS cost reduction: findings (Phase 1)

Research date: 12 Dec 2026. All evidence was gathered read-only: AWS describe/list/get calls, CloudWatch metrics, Cost Explorer, CloudTrail event history, WAF logs, a read-only copy of the Terraform state, and the three repos. Nothing was changed in AWS or Terraform.

**Scope:** the management account (813984516777) and abd_wordpress (800653036500). AmG Prod (374140691354), AmG Dev (653145350609) and abd-training (529004977577) were **not checked**: no profile can reach them from this machine. Dave will sign in and check them. AmG is "Analyse my Golf", a possible future project, so the recommendation is to **empty those accounts rather than close them**. An empty account costs nothing, and a closed one can only be reopened within 90 days.

Where the live state differs from the brief, the live state wins. Each section ends with a list of differences.

## Summary

### What changed from the brief

1. **The CloudFront flat-rate design can't be built.** VPC origins need the Business plan ($200/month per distribution), and each plan covers one apex domain, with at most 3 Free plans per account. We serve 7 WordPress apex domains plus Tulox. **Pay-as-you-go CloudFront costs $0** at our traffic (about 1.25M requests and 72 GB a month, inside the always-free 10M requests and 1 TB), and VPC origins are free on it. See 1.1 and 1.5.
2. **AWS WAF pricing changes on 1 Feb 2027:** $7.30 per protected resource plus $0.60 per million requests, with no web ACL, rule or WCU charges. The regional ACL falls from about $25 to about $8/month **with no work from us**. So the WAF review is mainly about protection, and the 1,500 WCU target matters only until 31 Jan 2027.
3. **Workstream 2 is already done.** The ECS hosts, the Tulox host and the tasks are already private, with egress through the fck-nat `t4g.nano` (ASG of 1, weekly refresh, alarms). The S3 gateway endpoint exists. There are **4 public IPv4 addresses, not 5**: 3 on the ALB and 1 on the NAT.
4. **The ~550k KMS requests a month aren't S3.** They're `aws/ssm` decrypts from wp-cron tasks reading about 11 SecureStrings every 5 minutes for each of 6 sites, costing about $1.70/month. S3 Bucket Keys wouldn't change it.
5. **The duplicate trail is `abd-default`.** It isn't in Terraform, and it has been delivering into a bucket that doesn't exist (`NoSuchBucket`) since April 2019, while paying for a second copy of management events and all S3 and Lambda data events.
6. **The WAF protects almost nothing today.** All 9 managed groups and the login rate limit are in **count**. Only the xmlrpc rule blocks. The ACL is 12 days old, so the analysis uses every logged request (554k) rather than 30 to 90 days of history.
7. **DLM can't prune Packer AMIs.** It only manages AMIs that it created itself. Use the existing `make prune KEEP=3 DELETE=yes`, run after each build, with a Recycle Bin rule as the undo.

### Spend (Cost Explorer, 12 Nov to 12 Dec 2026, including tax)

| Account | 30 days | Biggest items |
|---|---|---|
| abd_wordpress | $179.42 | Batch spot GPU $38.62 (mostly the 22 to 23 Nov incident), t4g.medium RIs $30.90, ALB $18.14, public IPv4 $15.41, RDS RI $9.67, hosted zones $9.50, EBS $8.29, WAF $7.45 |
| Management | $83.97 | **`abd-archive` S3 (Synology Hyper Backup, 10.4 TB) $57.65**, snapshots $7.14, KMS $5.88, CloudTrail $4.10, hosted zones $2.80 |
| AmG Prod | $5.65 | KMS $2.95, hosted zones $1.50, Secrets Manager $0.40 |
| abd-training | $0.77 | an 8 GB gp3 volume (not checked) |
| AmG Dev | $0.60 | hosted zones |

### Savings found (monthly, approximate)

| Item | Saving | Disruption | Section |
|---|---|---|---|
| WAF repricing on 1 Feb 2027 | about $17 | none (automatic) | 1.1, 5 |
| Delete the broken `abd-default` trail | $3.50 to $4 | none: it has delivered nothing since 2019 | 6.1 |
| Delete 7 unused KMS keys (30-day window) | about $7 (up to $10 with AmG Prod) | none: empty or missing buckets, 0 uses | 3 |
| Prune 6 old AMIs and 12 orphaned snapshots | about $5 | none | 4 |
| Delete unused hosted zones | about $4.50 | none: not delegated | 6.4, 1.13 |
| Turn off EC2 detailed monitoring | about $4.40 | low: new launch template version | 6.4 |
| Drop the Linux and Unix rule groups (under 1,500 WCU) | about $2 until 31 Jan, then $0 | none: both are in count | 5.7 |
| wp-cron every 15 minutes instead of 5 (optional) | about $1.10 | low: app behaviour | 3 |
| Narrow the S3 data-event selector on the trails | $0.50 to $1 | none | 6.1 |
| Remove the public ALB's 3 IPv4 addresses (workstream 1, after Tulox moves) | about $11 | high: traffic moves | 1 |
| **Total from changes** | **about $39 to $42** | | |

Things to watch:
- **Running two ALBs side by side costs about $19/month more.** Time workstream 1 to the Tulox move.
- **Stranded RIs:** the two t4g.medium RIs run to 2029. When Tulox leaves, about $11 to $15/month of that commitment goes unused unless the ECS hosts grow into it.
- **`abd-archive` grows by 0.5 to 0.7 TB a month** (about $3 more on every month's bill). Check the Hyper Backup rotation. Don't turn on the async archive tiers.
- **Data out:** the ALB is heading for about 115 GB a month, above the 100 GB free tier. CloudFront's 1 TB free allowance would absorb it.

### Decisions needed from Dave

1. **When will Tulox move?** That decides whether workstream 1 is built now or timed to the move.
2. Whether to keep the AmG accounts (emptied) or close them, and whether to renew `analysemygolf.com` and `.co.uk` (they auto-renew in Aug 2027 and Jan 2028).
3. The `abd-archive` Hyper Backup rotation (a Synology setting, not AWS).
4. The Cloudflare origin for `abd.training`, before its certificate and zone are removed from AWS.

## 1. CloudFront flat-rate, WAF and internal ALB

### 1.1 Verdict

**The design as briefed (flat-rate Free plans + VPC origin + internal ALB) is not possible.** Three separate rules in the CloudFront flat-rate plan docs block it:

1. **VPC origins ("Private origins within VPC") need the Business tier ($200/month per distribution)** or Premium. Free ($0) and Pro ($15) cannot use them.
2. **Each plan covers one distribution with at most one apex domain**, and an account gets **at most 3 Free plans**. We serve 7 WordPress apex domains (6 sites plus the daverix.uk redirect), plus Tulox's tulox.uk, tulox.co.uk and four redirect domains.
3. The **Free tier allows only 5 WAF rules**, with no WordPress/PHP/SQL rule groups, no WAF request logs, no access logs and no custom cache or origin request policies. Pro adds the WordPress rules and logs, but still has no custom cache policies and no VPC origins.

**What does work: pay-as-you-go (PAYG) CloudFront, inside the always-free allowance.** The always-free tier covers 1 TB and 10M requests a month, with "no limitations, all features available". VPC origins carry no extra CloudFront charge, and origin fetches from ALBs are free. Our total traffic is about 1.25M requests and 72 GB a month, so CloudFront itself would cost $0.

**AWS WAF repricing on 1 Feb 2027 changes the economics (applies to workstreams 1 and 5).** From that date WAF charges **$7.30/month per protected resource plus $0.60 per million requests**. Web ACL, rule, rule group and WCU charges disappear, and up to 2,500 WCU is included. Our regional ACL drops from about $25 to about $8/month **without any change from us**. On CloudFront PAYG, every distribution associated with the ACL is a separate $7.30 protected resource, so the right shape is **one distribution** for all the WordPress hosts.

**What workstream 1 actually saves** (abd_wordpress, monthly, eu-west-1 list prices):

| | Today (to 31 Jan 2027) | Do nothing, from 1 Feb 2027 | PAYG CloudFront + VPC origin + internal ALB (Tulox gone) |
|---|---|---|---|
| ALB | $18.40 + LCU (about $19) | about $19 | internal ALB, about $19 (fewer LCUs) |
| Public IPv4 on ALB (3 x $3.65) | $10.95 | $10.95 | $0 |
| WAF | about $25 (incl. WCU surcharge) | $7.30 + about $0.75 | $7.30 + about $0.30 |
| CloudFront | n/a | n/a | $0 (always-free tier) |
| **Total** | **about $55** | **about $38** | **about $27** |

So **workstream 1's own saving is about $11/month (the three ALB public IPs)**, roughly $130/year. The WAF saving arrives on 1 Feb 2027 whatever we do. The other benefits are real but aren't savings: edge caching of static assets, origin hidden from the internet, real client IP preserved, edge TLS and DDoS protection, and more WAF body inspection (up to 64 KB on CloudFront vs 8 KB on ALB, which matters for `SizeRestrictions_BODY`).

**Interim cost warning.** While both ALBs and both web ACLs exist, spend **goes up** by about $19 (second ALB) plus one more ACL or protected resource. Keep the overlap short (see 1.10).

### 1.2 Current ALB map (live, abd_wordpress 800653036500, eu-west-1)

| Item | Value |
|---|---|
| ALB | `abd-wordpress-ec2-asg`, internet-facing, IPv4 only, `abd-wordpress-ec2-asg-484784207.eu-west-1.elb.amazonaws.com` |
| Subnets | public a/b/c: `subnet-0df907fe45c9267fc`, `subnet-0168de8fbbb1262b8`, `subnet-0683ce2c76432b891` |
| Public IPs | 3 service-managed EIPs (`ServiceManaged=alb`): 52.208.210.113, 34.250.227.202, 34.247.0.78. Released with the ALB, so no orphan risk. |
| Security group | `sg-03b904db167d69d90` (`abd-wordpress-ec2-asg-alb`). In: 80 and 443 from 0.0.0.0/0. Out: 80 to `sg-0c1f936b4c9b3f9bd` (Tulox ASG), 32768-65535 to `sg-07d4e492f31529592` (ECS hosts). |
| Attributes | Access logs on, to `s3://abd-wordpress-access-log/alb/abd-wordpress-ec2-asg`. Idle timeout 60 s, `drop_invalid_header_fields` on, XFF append, deletion protection **off**. |
| Listener :80 | Redirects everything to HTTPS (301) |
| Listener :443 | `ELBSecurityPolicy-TLS13-1-2-2021-06`. Default cert abd-wp.uk, plus 14 SNI certs, one per hosted-sites domain (abd.training, tulox.uk, tulox.co.uk, daverix.uk, daverix.ai, analysisbydesign.co.uk, oranjj.uk, amyegillin.uk, blacklit.uk, baltihot.co.uk, copperkarahi.co.uk, copper-karahi.co.uk, jade-ladle.co.uk, tin-fryer.co.uk). Default action: fixed 404. |
| WAF | Regional web ACL `abd-wordpress-alb` associated with this ALB, logging to `s3://aws-waf-logs-abd-wordpress` |

**Listener rules (HTTPS), with every hostname served and its target:**

| Pri | Hosts | Action / target | Backend | 30-day requests |
|---|---|---|---|---|
| 100 | blacklit.uk, www., blacklit-uk.abd-wp.uk | TG `abd-wordpress-blacklit-uk` | ECS service blacklit-uk | 55,357 |
| 101 | analysisbydesign.co.uk, www., analysisbydesign-co-uk.abd-wp.uk | TG `abd-wp-analysisbydesign-co-uk` | ECS analysisbydesign-co-uk | 68,542 |
| 102 | amyegillin.uk, www., amyegillin-uk.abd-wp.uk | TG `abd-wordpress-amyegillin-uk` | ECS amyegillin-uk | 53,658 |
| 103 | oranjj.uk, www., oranjj-uk.abd-wp.uk | TG `abd-wordpress-oranjj-uk` | ECS oranjj-uk | 62,541 |
| 104 | baltihot.co.uk, www., baltihot-co-uk.abd-wp.uk | TG `abd-wordpress-baltihot-co-uk` | ECS baltihot-co-uk | 111,798 |
| 105 | daverix.ai, www., daverix-ai.abd-wp.uk | TG `abd-wordpress-daverix-ai` | ECS daverix-ai | 90,428 |
| 106 | daverix.uk, www., daverixuk.abd-wp.uk | 301 to daverix.ai | (redirect) | in 225,633 redirects |
| 107-110 | copperkarahi.co.uk, copper-karahi.co.uk, jade-ladle.co.uk, tin-fryer.co.uk (+ www.) | 302 to tulox.uk | (Tulox demo restaurant domains) | in redirects |
| 800 | tulox.uk, *.tulox.uk, tulox.co.uk, *.tulox.co.uk | TG `abd-wordpress-ec2-asg` | **Tulox EC2 ASG** (t4g.medium x1) | **803,942 (64%)** |
| 801 | mortgage.daverix.ai | TG `abd-wordpress-ec2-asg` | **Tulox EC2 ASG** | (included above) |
| 900 | hello.abd-wp.uk | TG `abd-wordpress-hello` | ECS hello | 4,048 |
| default | anything else | fixed 404 | | 81,325 |

Totals over 30 days (12 Nov to 12 Dec): 1,250,314 requests, 72.2 GB processed. The WAF saw 522k allowed, 17k blocked and 467k counted.

**Target groups:**
- The six WordPress TGs: HTTP:8080, instance targets (ECS bridge mode, dynamic host ports), health check `/healthz` every 15 s (2/3), dereg 30 s, stickiness off.
- Tulox TG: HTTP:80, health check `/up` every 60 s, unhealthy threshold 10, dereg 300 s, stickiness off.
- hello: HTTP:80, health check `/`.

**Backends:** the 2 ECS hosts (t4g.small) and the Tulox instance are all in **private app subnets with no public IP** already. Egress goes through the NAT instance `i-00b5e2e55df386508`.

### 1.3 DNS pointing at the ALB

Every hosted zone is in **abd_wordpress**. All records below are alias A records to the ALB, so they effectively take the ELB's 60 s TTL. The `www` CNAMEs already have TTL 60. **No TTL lowering is needed before cutover.**

| Zone | Records to ALB | Live? |
|---|---|---|
| blacklit.uk, amyegillin.uk, oranjj.uk, analysisbydesign.co.uk, baltihot.co.uk, daverix.ai, daverix.uk | apex (www is a CNAME to apex) | yes, delegated to Route 53 |
| daverix.ai | **`*.daverix.ai` CNAME to daverix.ai** | yes. **Gotcha:** mortgage.daverix.ai (Tulox) currently resolves through this wildcard. When the daverix.ai apex moves to CloudFront, mortgage.daverix.ai would follow it unless it gets its own record first. |
| tulox.uk, tulox.co.uk | apex + `*` | yes |
| copperkarahi.co.uk, copper-karahi.co.uk, jade-ladle.co.uk, tin-fryer.co.uk | apex | yes |
| abd-wp.uk | apex, `hello`, preview names (`<site>-<tld>.abd-wp.uk`), **plus 11 old-host names with no listener rule** (abd-wp.uk apex, abdtraining, amyegillinuk, analysisbydesigncouk, baltihotcouk, blacklituk, daverixai, daverixuk*, oranjjuk, rixinteriorscouk, tuloxcouk). Except daverixuk, which matches rule 106, these all get the 404. | yes, dead records |
| **rixinteriors.co.uk** | apex | **No.** The domain is delegated to IONOS (`ns1092.ui-dns.*`): apex 217.160.0.230, www to Squarespace. The Route 53 zone is unused. |
| **abd.training** | apex | **No.** Delegated to **Cloudflare** (proxied IPs 104.21.56.250, 172.67.157.60). The Route 53 zone is unused. The ALB still carries an abd.training cert but has no rule for it. I can't see the Cloudflare origin. Check it before removing the cert. |

The management account has **no zones pointing at the ALB**. Its 11 public zones are covered under "Other findings".

### 1.4 Terraform ownership

| Piece | Template | Params (state key) |
|---|---|---|
| Public ALB, :80/:443 listeners, default cert (abd-wp.uk), Tulox TG, rules 800/801, ALB SG | `compute/ec2-asg` (`alb.tf` to module `abd-cloud-modules/compute/alb`, which already has `var.internal`; `security-groups.tf`) | `wordpress-vpc/app.wordpress` (`wordpress-vpc/app.wordpress/ec2-asg`) |
| ALB egress to ECS dynamic ports / ECS hosts ingress | `compute/ec2-asg` (`asg_ingress_security_groups`) | `wordpress-vpc/ecs.hosts` |
| WordPress and hello TGs, rules 100-105 and 900, preview alias records in abd-wp.uk | `compute/ecs-service` (`load-balancer.tf`). It binds to **one** ALB via `load_balancer_name` (default `ec2-asg`) and builds `load_balancers` as a one-element list. | `wordpress-vpc/svc.<site>` (`.../svc.<site>/ecs-service`) |
| eu-west-1 ACM certs, SNI attachment to the :443 listener, redirect rules 106-110, apex/wildcard alias records, www CNAMEs | `network/dns` (`ssl-cert.tf`, `load-balancer.tf`, `web.tf`) | `wordpress-vpc/hosted-sites/<domain>` (`.../public-zones/<domain>`) |
| Regional web ACL, IP sets, ALB association (by `alb_name`), S3 logging | `security/waf` (`scope = "REGIONAL"` hardcoded) | `wordpress-vpc/waf` (`.../waf/alb`) |
| CloudFront | `compute/ec2-asg/cloudfront.tfx` and `route53-cloudfront.tfx` are disabled **Terraform 0.11-era** files (interpolation-only strings, `map()`, `forwarded_values`, TLSv1 origin protocols). `forwarded_values` is also a flat-rate "unsupported legacy feature". **Not worth reviving.** Write a new template. | n/a |

### 1.5 Flat-rate plan check against what we'd use

| Need | Free | Pro ($15) | Business ($200) | PAYG |
|---|---|---|---|---|
| VPC origin to internal ALB | **no** | **no** | yes | yes, no surcharge |
| Distributions/apex domains | 1 apex per plan, max 3 Free per account | 1 apex per plan | 1 apex per plan | unlimited aliases per distribution (cert-limited) |
| WAF rules | **5** | 25 | 50 | no rule cap (WCU over 1,500 is surcharged until 31 Jan 2027; 2,500 WCU included from 1 Feb 2027) |
| WordPress/PHP/SQL managed rules | **no** | yes | yes | yes |
| WAF logs / access logs | **no** | yes | yes | yes (paid separately) |
| Custom cache policies (needed: Host in the cache key, cookie-less static key) | **no** (default rules only) | **no** | yes | yes |
| Custom origin request policies | no (managed only) | no | yes | yes |
| Cache behaviours | 5 | 10 | 50 | 25 default |
| Request body inspection | 16 KB | 16 KB | 64 KB | 16 KB default, up to 64 KB |
| WebSockets | yes | yes | yes | yes |
| Custom WAF rule groups | unsupported on any plan (use individual rules) | | | yes |
| Lambda@Edge | allowed, billed PAYG | | | n/a |
| Traffic allowance | 1M req / 100 GB | 10M / 50 TB | 125M / 50 TB | 10M / 1 TB always free, account-wide |

Per-site traffic (54k-112k requests a month each) would fit Free allowances, but VPC origins, the rule limit and the missing WordPress rules rule it out. The only plan-based route that keeps an internal ALB is Business at $200/month **per apex domain**, which is out of the question.

A plan with the **public** ALB as origin (no VPC origin) keeps the 3 public IPs, still needs 7+ distributions (3 Free + 4 or more Pro at $15 each), and Free gives no WordPress rules. That costs more than today.

### 1.6 Terraform support

- Installed providers: mostly **6.47.0** in `.terraform` caches, one dir on 6.74.0. Constraint is `~> 6.0`, latest released 6.75.x.
- `aws_cloudfront_vpc_origin`: supported (added in 5.x; a 6.17 regression was fixed in a later 6.x, so 6.47+ is fine).
- **Flat-rate plans can be managed in Terraform** with `aws_pricingplanmanager_subscription` (**new in v6.69.0, 14 Oct 2026**): `plan_family = "CloudFront"`, `plan_tier`, `resource_arns` (exactly one distribution and one web ACL, optionally the hosted zone). Paid tiers default to `approval_mode = "MANUAL"`, which stays `PENDING_APPROVAL` until a separate `ApprovePaidSubscription` call. Distributions using `forwarded_values` are rejected. Using it means `init -upgrade` on that param dir. **Not needed for the recommended PAYG design.**
- **No console-only steps** in the recommended design. The one-off ACM quota increase (see 1.8) is done in Service Quotas (console or CLI).
- **No us-east-1 provider alias exists in any template.** The `abd-cloud-modules/security/ssl-certs` module creates its own provider from `certificate_region` with `assume_role`, so it can issue a us-east-1 cert as it is. A CLOUDFRONT-scope web ACL must also be created in us-east-1, so the new template needs an `aws.us_east_1` alias (same `assume_role` as `common/providers.tf`). The `security/waf` template hardcodes `scope = "REGIONAL"` and an ALB association. It needs a `scope` variable and the association made optional, or the CloudFront ACL goes in the new template.

### 1.7 VPC origin requirements against our VPC

| Requirement | abd-wordpress VPC (`vpc-00ae5d2141d9f2724`, 10.240.0.0/21) | Met? |
|---|---|---|
| Internet gateway attached | `igw-09fe06c1a1ce5223f` | yes |
| Private subnet with a free IPv4 address | `pvt-web` a/b/c are /25s (10.240.1.0/25, 10.240.1.128/25, 10.240.2.0/25), routed via the NAT instance, nothing in them yet. Natural home for the internal ALB. | yes |
| SG on the origin | New internal ALB SG: 443 in from managed prefix list `pl-4fa04526` (`com.amazonaws.global.cloudfront.origin-facing`). Or, after the VPC origin exists, from the service-managed `CloudFront-VPCOrigins-Service-SG` (tighter, needs a second apply). The prefix list counts as many rules against the SG rule quota, so keep it in its own SG. | to build |
| NACLs | Inbound NACLs aren't evaluated; outbound must allow ephemeral 1024-65535. Default NACLs are in use. | yes |
| Not supported | gRPC, and Lambda@Edge origin triggers | not used |

### 1.8 Certificates

- **us-east-1 (abd_wordpress):** only one cert, `abd-wp.uk`, **EXPIRED**, not in use. Delete it (free, cosmetic).
- **eu-west-1:** 15 issued certs, all attached to the public listener. They can be attached to the internal ALB's listener as well, since a cert can sit on several listeners.
- One distribution has one viewer certificate. The WordPress hostnames come to about **15 names**: 7 apexes plus wildcards or `www`, plus `*.abd-wp.uk` for preview and hello. ACM's default is **10 domain names per certificate**, adjustable to 100 through Service Quotas, free. Ask for 25 in us-east-1 before the build, or split the hosts over two distributions (at $7.30 each for WAF from Feb 2027).
- Validation: DNS, in the existing Route 53 zones, via the `ssl-certs` module with `certificate_region = "us-east-1"`.

### 1.9 Application specifics

**WordPress (abd-cloud-containers `images/wordpress`, `images/php`):**
- `wp-config.php` sets `$_SERVER['HTTPS']='on'` only when `X-Forwarded-Proto: https`. `WP_HOME`/`WP_SITEURL` are `https://...` and `FORCE_SSL_ADMIN` is on. The ALB sets `X-Forwarded-Proto` from **its own** listener, so **the VPC origin must connect to the internal ALB over HTTPS (443, TLSv1.2)**. An HTTP origin would cause redirect loops. With the AllViewer origin request policy CloudFront forwards the viewer `Host`, so the internal listener needs the same SNI certs (above).
- nginx trusts `X-Forwarded-For` from 10/8 with `real_ip_recursive on`. Via a VPC origin the ALB sees a private CloudFront ENI address and appends it, so the real client IP still comes through. Check it in the container logs during testing.
- Static assets (`css|js|png|jpg|webp|woff2|svg|pdf...`) already send `expires max`. `WP_CACHE=true`, and W3TC paths exist in the nginx config.
- Proposed behaviours (PAYG, custom policies allowed):
  - **Default `*`:** a custom cache policy honouring origin `Cache-Control`, default TTL 0, with **Host, all query strings and all cookies** in the key. Origin request policy Managed-AllViewer. Anonymous HTML is cached only if WordPress/W3TC says so. Logged-in users (`wordpress_logged_in_*`, `wp-*`, `comment_author_*` cookies) never share cache entries.
  - **`/wp-admin/*`, `/wp-login.php`, `/xmlrpc.php`, `/wp-json/*`, `/wp-cron.php`, `*preview=true*` (via default TTL 0):** Managed-CachingDisabled + AllViewer.
  - **`/wp-content/*`, `/wp-includes/*`:** a custom cache policy with **Host + query strings (`ver=`)** in the key, **no cookies**, honouring `expires max`.
  - **The cache key must include `Host` in every cached behaviour**, because one distribution serves many sites with identical paths. Managed CachingOptimized does **not** include Host, so it's unsafe here.
- The daverix.uk redirect (rule 106) and the default 404 can stay as rules on the internal ALB, since CloudFront forwards Host. Viewer HTTP to HTTPS moves to `redirect-to-https`.
- The WAF Jetpack xmlrpc rule matches on the `Host` header and the trusted IP is the viewer IP. Both behave the same behind CloudFront.

**Tulox (the ASG, `DeployTarget=tulox`):** Laravel on PHP 8.5 FPM, built from the shared `abd-wp-php83-*` AMI. From the abd-cloud-packer docs:
- **Laravel Reverb websockets**, proxied on `/app/` (baked in, `BROADCAST_CONNECTION=log` until enabled)
- Stripe webhooks and Stripe-sent mail
- `/login` (rate-limit rule)
- wildcard tenant hosts `*.tulox.uk` and `*.tulox.co.uk` (for example `go.tulox.uk`)
- SES, and 64% of all ALB traffic
- the four demo restaurant domains redirect to it, and mortgage.daverix.ai is served by the same instance

No stickiness is set. CloudFront handles websockets and wildcard aliases, but it would need its own behaviours, a wildcard cert and webhook testing.

### 1.10 Recommendation

**Tulox: keep it off CloudFront.** Leave Tulox, mortgage.daverix.ai and the four redirect domains on the existing public ALB until Tulox moves. Putting it on CloudFront means websocket, webhook and wildcard-tenant work that's thrown away when it leaves.

**Timing: run the build close to the Tulox move.** The public ALB (and its $10.95 of IPs) can only go once Tulox has left. Until then a second ALB adds about $19/month and a second ACL. So:
- If Tulox leaves within about a month, build steps 1-3 now and cut over WordPress straight away.
- If Tulox is further off, either defer workstream 1 and do workstream 5 now (it only matters until 31 Jan 2027), or accept the overlap cost for the security and caching benefits.

**Design: PAYG.** One CloudFront distribution for all the WordPress hosts, one CLOUDFRONT web ACL, a VPC origin to a new internal ALB in `pvt-web`. No flat-rate plan.

**Sequence (each step is reversible; traffic moves only in step 5):**

0. **Prep, no traffic impact:**
   - Request an ACM "domain names per certificate" increase to 25 in us-east-1.
   - Add an explicit `mortgage.daverix.ai` alias A record to the **public** ALB, so it no longer depends on `*.daverix.ai`.
   - Bump the provider in the new template's param dir only if a pricing plan is ever wanted.
1. **Internal ALB** in `pvt-web` a/b/c, with its own SG (443 from `pl-4fa04526`). HTTPS listener only, same SNI certs, default 404.
   - **Template work:** reuse `abd-cloud-modules/compute/alb` with `internal = true`, in a new small template or a new `network/cloudfront`-style template.
   - ECS hosts SG: add ingress from the new ALB SG (`ecs.hosts` `asg_ingress_security_groups`).
   - Extend `compute/ecs-service` to take a **list** of ALBs, so each WordPress service gets a second TG and rule on the internal ALB. ECS allows up to 5 `load_balancer` blocks. The change is an **in-place service update that triggers a rolling deployment**. Check that the plan shows `~ update in-place`, not `-/+`.
   - Add a daverix.uk redirect rule on the internal ALB (`network/dns` `redirect_priority` on a second listener, or in the new template).
   - The old ALB is untouched.
2. **Edge:**
   - us-east-1 cert (via `ssl-certs`, `certificate_region = "us-east-1"`).
   - CLOUDFRONT web ACL in us-east-1, with the workstream 5 rule set and **every new or changed rule in count**, logging to an `aws-waf-logs-*` bucket. Check bucket-region rules for CloudFront-scope logging at build time.
   - `aws_cloudfront_vpc_origin` (https-only 443, TLSv1.2) and `aws_cloudfront_distribution` with the aliases, cache and origin request policies, `redirect-to-https`, HTTP/2+3, IPv6 on, PriceClass_100 (fine within the free tier) and standard logs if wanted.
   - Optionally tighten the ALB SG to `CloudFront-VPCOrigins-Service-SG` after the first apply.
3. **Test without DNS changes:** `curl --resolve <host>:443:<CloudFront IP>` against the real hostnames (CloudFront routes on SNI/Host). Check:
   - the home page and `x-cache` on a static asset (Miss then Hit)
   - login and wp-admin with cookies (never `Hit`)
   - posting a comment
   - Jetpack xmlrpc on amyegillin.uk and daverix.ai
   - the daverix.uk redirect, and the 404 for an unknown host
   - the client IP in container logs
   - the WAF count metrics
4. **Remove the dead weight first:** the abd-wp.uk old-host records that 404, the unused rixinteriors.co.uk and abd.training zones (after checking Cloudflare's origin), and the expired us-east-1 cert.
5. **DNS cutover, one site at a time,** lowest risk first: blacklit, amyegillin, oranjj, analysisbydesign, baltihot, then daverix.ai and daverix.uk last. Change the apex alias to the distribution (zone `Z2FDTNDATAQYW2`); `www` follows as a CNAME. Re-test after each. **Rollback:** point the alias back at the ALB (60 s). Preview hostnames (`*.abd-wp.uk`) and hello follow, or retire them.
6. **Drain the public ALB of WordPress:** once its per-TG RequestCount for the WordPress TGs is about 0 for a few days, drop the old TGs and rules from `ecs-service` (another rolling deploy) and detach the WordPress certs. The public ALB now serves only Tulox.
7. **After Tulox moves:**
   - delete the public ALB (`enable_load_balancer = false` or destroy `app.wordpress`); its EIPs go with it
   - delete the regional web ACL, IP sets and logging config (`wordpress-vpc/waf`)
   - delete the Tulox DNS records and the old ALB access-log prefix
   - remove `protect` handling in the sequence CSV as needed

**Why this order:** everything up to step 4 adds resources beside the live path. Step 5 moves one hostname at a time with a 60-second rollback. Deletions (6, 7) happen only once metrics show no traffic.

### 1.11 Risks

| Risk | Mitigation |
|---|---|
| A WordPress redirect loop if the origin protocol is HTTP | HTTPS-only VPC origin. Test with curl before DNS changes. |
| Cross-site cache collisions on one distribution | Host in every cache key. Test assets on two sites. |
| Logged-in pages cached | All cookies in the default key, default TTL 0, CachingDisabled on admin/login paths |
| mortgage.daverix.ai following `*.daverix.ai` to CloudFront | Explicit record first (step 0) |
| ECS service update replacing services | Read the plan for in-place; deploy one service at a time |
| ACM 10-name limit | Quota request in step 0, or two distributions |
| WAF false positives on the new ACL | Count mode first; the CloudFront 16-64 KB body limit replaces the ALB's 8 KB |
| SPOF: the NAT instance doesn't affect inbound (CloudFront to ALB is private) | n/a for workstream 1 |
| Interim double cost | Short overlap, tied to the Tulox move |
| Deletion protection is off on the public ALB | Leave as is (it's being deleted); turn it on for the new internal ALB |

### 1.12 Differences from the brief

- **The flat-rate Free + VPC origin design isn't available**: VPC origins need Business ($200 per distribution), and each plan covers 1 apex domain, with a maximum of 3 Free plans.
- **WAF is repriced on 1 Feb 2027** (per resource and per request, no rule or WCU charges). The regional ACL falls to about $8 by itself, and the WCU surcharge (workstream 5 target) only matters until 31 Jan 2027.
- "An ECS service (WordPress)" is actually **six WordPress ECS services plus hello**, on 2 EC2 hosts in bridge mode with dynamic ports.
- **Tulox is 64% of ALB traffic.** It also serves mortgage.daverix.ai, and four demo restaurant domains redirect to it.
- Public IPv4: **4 in use**, not 5: the 3 ALB EIPs and the NAT instance. The ECS hosts and the Tulox instance are already private with no public IP. A 5th may come from the AWS Batch image-fleet ASG, which launches into **public** subnets when it runs. That's for workstream 2.
- No TTL lowering is needed: all ALB records are aliases, and the CNAMEs are already 60 s.
- us-east-1 has only an expired cert, so a new one is needed.

### 1.13 Other findings (outside workstream 1)

- **Management account Route 53, about $5/month of unused zones:**
  - not delegated to these zones: analyzemygolf.net, analyzemygolf.co.uk, analyzemygolf.com, analysemygolf.net, abyd.it, global-abd.analysisbydesign.co.uk, services.analysisbydesign.co.uk
  - delegated to IONOS (1and1), so these Route 53 zones are unused: analysemygolf.com, analysemygolf.co.uk
  - a **duplicate `analysisbydesign.co.uk`** zone; the live one is in abd_wordpress
  - daverix.me is live
  - The private zone int.services... is $0.50 too. Check before deleting.
- **abd_wordpress:** the rixinteriors.co.uk and abd.training zones aren't delegated ($1/month). There are 11 dead abd-wp.uk records. The expired us-east-1 abd-wp.uk cert can go.
- **Regional WAF managed rules are all in `count`** (`managed_rules_mode = "count"`), so they protect nothing yet while costing WCU. For workstream 5.

### 1.14 Evidence

- `aws elbv2 describe-load-balancers | describe-load-balancer-attributes | describe-listeners | describe-listener-certificates | describe-rules | describe-target-groups | describe-target-group-attributes | describe-target-health` (abd_wp)
- `aws ec2 describe-subnets | describe-route-tables | describe-internet-gateways | describe-instances | describe-network-interfaces | describe-addresses | describe-security-groups | describe-managed-prefix-lists`
- `aws autoscaling describe-auto-scaling-groups`, `aws ecs list-services`
- `aws route53 list-hosted-zones | list-resource-record-sets` (abd_wp, abd_global) plus `dig NS @1.1.1.1` set comparison
- `aws acm list-certificates` (us-east-1, eu-west-1), `aws cloudfront list-distributions | list-vpc-origins`, `aws wafv2 list-web-acls | list-resources-for-web-acl`
- CloudWatch `AWS/ApplicationELB` RequestCount, ProcessedBytes, HTTP_Fixed_Response_Count, HTTP_Redirect_Count per LB and TG, and `AWS/WAFV2` Allowed/Blocked/CountedRequests, 30 days to 2026-12-12
- Repo: `tf-templates/compute/{ec2-asg,ecs-service}`, `network/dns`, `security/waf`, `abd-cloud-modules/{compute/alb,security/ssl-certs}`, params `app.wordpress`, `waf`, `svc.*`, `hosted-sites/*`, `abd-cloud-containers/images/{wordpress,php}`, `abd-cloud-packer/docs/work-packages/wp-007*`, `wp-008*`
- Docs: [CloudFront flat-rate plans](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/flat-rate-pricing-plan.html) (features table, quotas, unsupported features), [VPC origins](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html), [CloudFront PAYG pricing](https://aws.amazon.com/cloudfront/pricing/pay-as-you-go/) (always-free tier, VPC origin fetches free), [AWS WAF pricing](https://aws.amazon.com/waf/pricing/) (from 1 Feb 2027), [provider CHANGELOG](https://github.com/hashicorp/terraform-provider-aws/blob/main/CHANGELOG.md) (6.69.0 `aws_pricingplanmanager_subscription`), [`aws_pricingplanmanager_subscription` docs](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/pricingplanmanager_subscription), [AWS announcement, Sep 2026](https://aws.amazon.com/about-aws/whats-new/2026/09/cloudfront-flat-rate-pricing-plans-api/)

## 2. Egress through the NAT instance

**Headline: most of this workstream is already done.** WP-01 (live since 2026-11-11) replaced the NAT gateway with a self-healing fck-nat instance, and WP-04/WP-05 put every workload host in private subnets. No ECS task or workload instance holds a public IPv4 today. The only public IPv4 addresses in `abd_wordpress` are the internet-facing ALB's nodes and the NAT instance. Removing the ALB's addresses is a by-product of workstream 1, not something this workstream can do on its own. There is no Terraform change to make under workstream 2 beyond two optional tidy-ups (below).

Evidence gathered read-only on 2026-12-12 with `aws-vault exec abd_wp` / `abd_global` (EC2, ELBv2, ECS, Batch, Auto Scaling, CloudWatch, CloudTrail Event history, Cost Explorer).

### 2.1 The NAT instance

| Item | Live value |
|---|---|
| Params target | `abd-wordpress/wordpress-vpc/nat-instance` (template `compute/ec2-asg`), runbook `docs/runbooks/nat-instance.md` |
| ASG | `abd-wordpress-nat`, min 1 / desired 1 / max 2, public subnets in 1a/1b/1c |
| Instance | `i-00b5e2e55df386508`, `t4g.nano`, fck-nat AL2023 arm64 (`ami-05c64c481ea7c810b`), currently eu-west-1c, launched 2026-12-08 04:00 by the weekly refresh |
| Source/dest check | Disabled (set by `nat-route-flip.sh` at boot) |
| Public IP | Auto-assigned (floating) `18.202.232.230`, not an EIP. Changes on every refresh |
| Security group | `sg-02a0a3349353c12ff` (`abd-wordpress-nat-ec2`), ingress from `10.240.0.0/21` |
| CPU credits | `unlimited`; detailed monitoring on |
| Routes it owns | `0.0.0.0/0` in `abd-wordpress-private-eu-west-1a/b/c` (`rtb-079fc1e15410aaefd`, `rtb-0fcb9110b1adaed65`, `rtb-033f8912f07f637cc`), which serve every `pvt-app`, `pvt-web`, `pvt-db` and `pvt-cache` subnet |
| Recovery | Launch hook `nat-route-flip` (instance repoints the routes at itself before going InService, rolls back on failure), `nat-drain` hook, weekly refresh drill Tuesdays 04:00 (5 of 5 successful since 11 Nov), alarms `nat-no-in-service-instances` and `nat-status-check-failed` (both OK) |
| VPC endpoints | S3 **gateway** endpoint `vpce-0e769abf5fe4a0f20` on all three private route tables. No interface endpoints |

**Load (30 days to 12 Dec, ASG-level CloudWatch):**

| Metric | Value | t4g.nano limit |
|---|---|---|
| CPU average / daily max | 0.22% / 2.3% | Baseline 5% per vCPU |
| CPUCreditBalance | Never drawn down (min 0.5 only at launch, unlimited mode gives no launch credits); no surplus credits charged | |
| NetworkOut total | 23.4 GB in 31 days (~0.75 GB/day) | |
| Busiest hour | 0.50 GB out (~1.1 Mbit/s averaged over the hour) | Baseline ~32 Mbit/s, burst to 5 Gbit/s |

The NAT has roughly 30 times headroom at its network baseline, and much more in burst. Workstream 2 adds **no load**, because every host that would move behind it is already behind it. Workstream 1 adds none either: a CloudFront VPC origin reaches the internal ALB directly through AWS's network, not through the NAT. The only thing that could stress a `t4g.nano` is moving the GPU fleet behind it (see 2.4).

**Single point of failure.** The prompt asks whether the NAT is a single point of failure for egress. It is, but the cheap mitigation it suggests (ASG of 1 with auto-recovery) **already exists, and goes further**: the ASG replaces a failed instance in any of the three AZs and the replacement takes the routes itself. The accepted gap is a few minutes of outbound-only loss (WP-01). Inbound web traffic is unaffected. What depends on egress: outbound mail via the `smtp` service and SES, Stripe and other API calls from Tulox and WordPress, plugin and update fetches, ECR API calls when a task starts, and CloudWatch Logs. All of these retry or tolerate a few minutes' gap. **Verdict: acceptable for these workloads; no change.** The one open gap is already noted in the runbook: nothing alerts if the weekly refresh fails while the old instance stays InService. A refresh-failure alarm (an EventBridge rule on `EC2 Instance Refresh Failed` to `abd-alerts`) is cheap and worth adding, but it is reliability work, not cost.

### 2.2 Public IPv4 inventory

**abd_wordpress, eu-west-1** (the only region with any ENIs or EIPs; all 17 enabled regions checked):

| ENI | Public IP | Holder | Subnet | Today | After workstream 1 |
|---|---|---|---|---|---|
| `eni-04bdd5409786ab1bc` | 52.208.210.113 (service-managed EIP) | ALB `abd-wordpress-ec2-asg` node, 1a | public-1a | Public | **Gone** (ALB replaced by internal ALB) |
| `eni-067563928c42c86e1` | 34.247.0.78 (service-managed EIP) | ALB node, 1b | public-1b | Public | **Gone** |
| `eni-000450093db887067` | 34.250.227.202 (service-managed EIP) | ALB node, 1c | public-1c | Public | **Gone** |
| `eni-01d1756764f297904` | 18.202.232.230 (auto-assigned) | NAT instance | public-1c (floats) | Public | Public (needed for egress) |
| ECS hosts `i-0d76d158718bd6186`, `i-0d06df7fe3bec350b` (`t4g.small`, ASG `abd-wordpress-ecs-hosts`) | none | ECS capacity provider | pvt-app 1b/1c | Private | Private |
| Old host / Tulox `i-018d66c9a1f5c53a9` (`t4g.medium`, ASG `abd-wordpress-ec2-asg`) | none | Tulox (and WordPress fallback) | pvt-app 1c | Private | Private (until WP-09 retires it) |
| ECS tasks: 7 WordPress/hello services | none | `bridge` network mode on the private hosts | n/a | Private | Private |
| ECS task: `smtp` | none | `awsvpc`, `assignPublicIp = DISABLED`, pvt-app subnets | pvt-app | Private | Private |
| EFS mount targets (3), RDS ENI | none | | private | Private | Private |
| Bastion `i-0c93cb2cf9849b3c8` (`t3.micro`, stopped) | none while stopped | Ad hoc | public-1a (`MapPublicIpOnLaunch = true`) | Public only while running | Unchanged |
| AWS Batch `poc-tulox-image-fleet` (g5.2xlarge spot, 0 to 32 vCPU) | auto-assigned while running | GPU fleet | public 1a/1b/1c | Public only while running | Unchanged (see 2.4) |

Unattached EIPs: **none** in either account. The three EIPs in `abd_wordpress` are the ALB's service-managed addresses.

**Management account (813984516777):** no public IPv4 at all. The `services` VPC (`vpc-0056013eaa4eef5ce`, `10.0.0.0/21`) has no NAT gateway, no EIPs and no ENIs with a public IP in eu-west-1, eu-west-2 or us-east-1. Cost Explorer shows no PublicIPv4 charge for it.

**Billing reconciliation (Cost Explorer, `EU-PublicIPv4:InUseAddress`, abd_wordpress):**

| Period | IPv4-hours/day | Addresses | Why |
|---|---|---|---|
| 1 to 8 Dec | 96 to 141 | 4 to 6 | 3 ALB nodes + NAT, plus (a) **the ALB scaling out**: ElasticLoadBalancing attached extra addresses 13 times in that week (1, 3, 4, 5, 7, 8 Dec), and (b) GPU fleet bursts on 2 and 4 Dec (4 to 8 g5 spot instances for 30 to 75 minutes each) |
| 9 to 11 Dec | exactly 96 | 4 | 3 ALB nodes + NAT |

So the prompt's "~5 in-use addresses, ~$17/month" is right as an average, but the **steady state is 4 addresses (~$14.60/month at $0.005/hour)**, and the variable part is mostly the ALB's own scaling. November's $14.75 also included the old NAT gateway's EIP until its teardown on 11 Nov.

**Before and after:**

| | Addresses (steady) | Monthly |
|---|---|---|
| Today | 4 (3 ALB + NAT), peaking at 6 when the ALB scales | ~$14.60 to $17 |
| After workstream 1 (internal ALB behind a CloudFront VPC origin) | 1 (NAT) | ~$3.65 |
| **Saving** | 3+ | **~$11 to $13** |

The internal ALB has no public IPs. The VPC origin needs an internet gateway in the VPC (`igw-09fe06c1a1ce5223f` is attached) but holds no public IPv4 of its own. The saving belongs to workstream 1; count it once.

### 2.3 VPC endpoints

- **S3 gateway endpoint: present** on all three private route tables (free). ECR image layers come from S3, so image pulls already bypass the NAT for the bulk of their bytes.
- **Interface endpoints (ECR API, ECR DKR, CloudWatch Logs, SSM, STS): not recommended.** Each costs about $0.011/hour per AZ in eu-west-1 (~$8/month per AZ, so ~$16 to $24/month per service across 2 to 3 AZs) plus $0.01/GB. The entire NAT path carries ~23 GB/month. A NAT instance has no per-GB processing charge, and traffic to regional AWS service endpoints is a few cents at most. Even if all 23 GB were billed as internet egress at $0.09/GB, that is ~$2/month, less than a single interface endpoint in one AZ. I couldn't confirm the exact rate that applies to NAT-to-AWS-endpoint traffic, but at this volume it doesn't change the answer.
- **Cross-AZ:** the NAT sits in one AZ, so hosts in other AZs pay $0.01/GB each way to reach it. `EC2 - Other` regional transfer was $0.23 for 1 to 11 Dec (~$0.60/month). Not worth one NAT per AZ.

### 2.4 Proposed changes (current versus proposed)

| Item | Current | Proposed | Saving | Disruption |
|---|---|---|---|---|
| ECS tasks with public IPs | None (`bridge` on private hosts; `smtp` awsvpc with `DISABLED`) | No change | none | none |
| Tulox ASG public IPs | None (pvt-app subnets, launch template has no public IP) | No change; it leaves with WP-09 | none | none |
| ALB public IPs | 3 (up to 6 when scaled) | Removed by workstream 1 | ~$11 to $13/month (counted in WS1) | Covered by WS1's cutover |
| NAT instance | `t4g.nano`, ASG of 1, route flip, alarms | Keep as is | none | none |
| Refresh-failure alert | Missing (runbook gap) | Optional: EventBridge rule to `abd-alerts` | none (reliability) | none |
| Interface endpoints | None | Keep none | avoids ~$16+/month each | none |
| GPU fleet subnets | Public subnets, public IP per instance while running | **Leave as is.** Moving it behind the NAT saves only cents a month (instances run for under an hour a few times a month), and model or image pulls by up to 4 GPU instances at once could saturate a `t4g.nano`'s ~32 Mbit/s baseline and starve egress for every site | none | n/a |

### 2.5 Risks

- **None from workstream 2 itself**, because nothing changes. The NAT load is unchanged by workstreams 1 and 2.
- The NAT's public IP floats on every weekly refresh. If any third party allow-lists our outbound IP (SMTP relay, a payment provider, an API), it breaks every Tuesday. WP-01 already accepted this; it is noted here because workstream 1 doesn't change it.
- Long-lived outbound connections reset on the Tuesday 04:00 refresh (documented in the runbook).

### 2.6 Doesn't match the prompt's notes

- "Plan to move the ECS tasks (and the ASG) into private subnets": **already done.** ECS hosts and the old host are in `pvt-app` subnets, tasks have no public IPs, and they already egress through the NAT.
- "~5 in-use addresses": the **steady state is 4**. The fifth and sixth are the ALB scaling out, plus brief GPU fleet bursts.
- "Probably the t4g.nano": confirmed, `t4g.nano` fck-nat, ASG-managed, unlimited credits.

### 2.7 Other costs noticed (outside this workstream)

- **EC2 detailed monitoring is hardcoded on** (`monitoring { enabled = true }` in `abd-cloud-modules/compute/launch-template/main.tf`) for every ASG instance: NAT, 2 ECS hosts and the old host. That is 7 one-minute metrics per instance, billed like custom metrics. `EU-CW:MetricMonitorUsage` was $3.97 in November (23 metric-months), and December is running at ~31 metric-months (~$6/month after the 10 free). Making it a variable that defaults to off, and leaving it on only where something needs 1-minute EC2 metrics, would save **~$3 to $6/month**. Check first that no alarm or scaling policy uses 1-minute `AWS/EC2` periods. Status checks are 1-minute regardless.
- **Data transfer out is currently free** because it fits in the 100 GB/month free tier: ELB 41.7 GB and ECR 8.6 GB for 1 to 11 Dec, $0 billed. ELB alone is on course for ~115 GB/month, so the free tier will soon be exceeded at ~$0.09/GB. This strengthens workstream 1: CloudFront flat-rate plans include their transfer. The **ECR egress to the internet** (8.6 GB in 11 days) means something outside AWS pulls images from ECR, probably CI or the dev Mac mini. It's free today; worth knowing.
- `EU-EBS:VolumeP-Throughput.gp3` (provisioned throughput above 125 MB/s on some gp3 volume in abd_wordpress) cost ~$0.96 in November and $0.14 so far in December. Small, but probably unneeded.
- abd-training (529004977577) bills an 8 GB gp3 volume (~$0.70/month), possibly orphaned. I couldn't check it, because the account isn't reachable from here.

## 3. KMS keys

Scope: every customer managed key (CMK) in the management account (813984516777) and abd_wordpress (800653036500), across every enabled region. CMKs exist only in eu-west-1 and us-east-1. AmG Prod (374140691354), AmG Dev (653145350609) and abd-training (529004977577) could not be reached from this session: see "Pending access".

Evidence sources: `kms describe-key` / `list-aliases` / `get-key-policy` / `list-grants` / `get-key-last-usage` (tracking began 23 Apr 2026), CloudTrail Event history over 90 days (`lookup-events` by key ARN), Cost Explorer KMS usage by operation (Nov to 11 Dec 2026), default encryption on every S3 bucket in both accounts, object-level `head-object` sampling, all 85 Terraform state files in `abd-tf-state` (read-only copy), IAM account authorisation details in both accounts, and greps across `abd-cloud`, `abd-cloud-params` and `abd-cloud-modules`. Service checks in eu-west-1, eu-west-2 and us-east-1 covered CloudTrail trails and Lake, CloudWatch Logs, EBS (default key, volumes, snapshots), RDS/Aurora and their snapshots, Secrets Manager, SSM SecureString, Lambda, SNS, SQS, ECR, EFS, Backup vaults, DynamoDB and Firehose. None of the candidate keys appears in any of them.

No key has any grants. No candidate key has a policy that names another account.

### Findings by key

| Account | Region | Key | Alias / description | References found | Verdict | Evidence |
|---|---|---|---|---|---|---|
| mgmt | eu-west-1 | `156a191c-2d54-4894-826c-cbaab978252d` | `cloudtrail-logs`, "global-abd-cloudtrail - S3 Bucket encryption key" (2019) | **Still the default encryption of the `global-abd-cloudtrail` bucket.** Terraform: `abd-global/cloudtrail.tfstate`, `module.cloudtrail-s3[0].aws_kms_key.bucket` (`deletion_window_in_days = 10`). No objects use it. | **Delete, after changing the bucket default first** | 0 KMS events in 90 days, never used since tracking began. The bucket's 584,668 objects (1.5 GB) all date from 13 Jun 2026 onwards, after `ee390d0d` was created (5 Jun 2026). 150 sampled objects, covering the first and last day of every month for both accounts, CloudTrail and digest files, in eu-west-1, eu-west-2 and us-east-1, were all `ee390d0d`. A 180-day lifecycle rule has expired everything older. No non-current versions. CloudTrail names `ee390d0d` explicitly on every write, so the bucket default is never used, but it would apply to any write without an SSE header. |
| mgmt | eu-west-1 | `e833ffe7-469c-44f4-a5d5-4664e8a4db95` | (no alias) global-abd-access-log bucket key | Default encryption of `global-abd-access-log`. Terraform: `abd-global/object-store/access-log.tfstate`, module key. | **Delete** (switch the bucket to SSE-S3 in Terraform) | The bucket is **completely empty**: no objects, versions or delete markers. No bucket in either account has server access logging enabled. 0 events, never used. |
| mgmt | eu-west-1 | `b023061e-4a6d-45c1-bf15-97dbb659ef0f` | (no alias) "abd-access-log - S3 Bucket encryption key" | **None.** The `abd-access-log` bucket no longer exists (404 globally). Not in any Terraform state, code, IAM policy or service. | **Delete** (CLI, it isn't in Terraform) | Orphaned by a bucket deleted long ago. 0 events, never used. |
| mgmt | eu-west-1 | `46432e67-2749-4e8c-b813-93be12d6b0cc` | (no alias) global-abd-lambda bucket key | Default encryption of `global-abd-lambda`. Terraform: `abd-global/object-store/lambda.tfstate`, module key. | **Delete** (switch the bucket to SSE-S3 in Terraform) | The bucket is **completely empty**. No Lambda functions in the account use a CMK. 0 events, never used. |
| mgmt | us-east-1 | `8134a4b3-fd3e-49c2-bf08-5ba8b24d829d` | `Abscientia` (2015) | **None.** Not in Terraform, code, IAM or any service in us-east-1. The key policy grants an IAM user by raw unique ID `AIDAJIL7HXIZJUKISJTOA`, so **that user has been deleted**. | **Delete** (CLI, it isn't in Terraform) | 0 events, never used. No us-east-1 buckets exist. |
| mgmt | eu-west-1 | `ee390d0d-3c6e-47a3-8d0e-61402785e425` | `global-abd-cloudtrail` | Both trails `global-abd-cloudtrail` (mgmt) and `abd-wordpress-cloudtrail` (abd_wordpress) use it. Terraform `abd-global/cloudtrail.tfstate`. | **Keep** | Last used today (`GenerateDataKey`). Rotation on. |
| abd_wp | eu-west-1 | `31d4aaa2-b232-4e0b-91be-9d973a7d235c` | (no alias) abd-training-edx bucket key (2020) | Default encryption of `abd-training-edx`. Terraform: `abd-wordpress/abd-wordpress/s3.training/object.tfstate`. | **Delete** (switch the bucket to SSE-S3, or retire the bucket) | The bucket is **completely empty**. 0 events, never used. |
| abd_wp | eu-west-1 | `b6e2b367-6006-45f8-b596-fc3b5fcc5abb` | (no alias) abd-wordpress-lambda bucket key | Default encryption of `abd-wordpress-lambda`. Terraform: `abd-wordpress/object-store/lambda.tfstate`. | **Delete** (switch the bucket to SSE-S3) | The bucket is **completely empty**. No Lambda functions. 0 events, never used. |
| abd_wp | eu-west-1 | `bb72ad25-373e-4793-bd39-792d01a448ad` | (no alias) abd-wordpress-html bucket key | Default encryption of `abd-wordpress-html` (491,041 objects, 2.6 GB). Holds every `archive/` and `premium/` object since at least Jun 2026. **Also encrypts SSM SecureString `/daverix/wordpress/claudeai_api_password`.** Named in IAM policies (efs-backup task role, the old EC2 ASG policy, the GitHub ECR push role). | **Keep** | Last used today. 1,645 `GenerateDataKey` calls in 90 days, from the nightly site archive uploads (`archive/<site>/<date>/*.tar.gz`). Older `config/` and `wordpress/` objects (2022 to 2025) use the AWS managed `aws/s3` key, which can't be deleted. |
| abd_wp | eu-west-1 | `f495651a-cde3-4673-8e0d-08113309a0d3` | `tulox-kiosk-signing` (27 Nov 2026) | Secrets Manager `tulox/kiosk/android-upload-key`. Terraform `security/kms-secret` template. | **Keep** | Created on purpose last month. Rotation on. |

Not deletable and not billed monthly: the AWS managed keys `aws/ssm` (`2efd40c5`), `aws/s3` (`c2a6e67b`), `aws/rds` (`46e20cd8`, which encrypts the live MySQL instance and all of its snapshots), `aws/elasticfilesystem` (`39f42e3c`) and `aws/backup` (`6b8d65c5`, 17 recovery points).

### Cost

| Account | Now (Nov 2026) | After deletions | Saving |
|---|---|---|---|
| mgmt | 6 CMKs, $6.00/month, requests negligible | 1 CMK, $1.00 | **$5.00/month** |
| abd_wordpress | 4 CMKs ($4.09), requests $0.94 (333k). December's rate is about 580k requests, $1.60/month | 2 CMKs ($2.00) | **$2.00/month** on keys, plus up to about $1.20/month on requests (see below) |
| AmG Prod | 3 CMKs, $3.00/month, no requests at all in Nov or Dec | pending access | up to $3.00/month |
| AmG Dev, abd-training | no KMS key charges | n/a | n/a |

Total confirmed: **about $7/month (about $84/year)**, up to $10/month if the AmG Prod keys also turn out to be unused. A scheduled key stops costing money once it is deleted at the end of its window, not when it is scheduled.

### Where the ~550k requests/month in abd_wordpress come from

The prompt's hypothesis (S3 SSE-KMS without Bucket Keys) is **wrong**. Cost Explorer shows 99.4% of the account's KMS requests are `Decrypt` (330,511 in Nov, 212,236 in 1 to 11 Dec). A sample of 1,500 Decrypt events found that 1,499 were against the AWS managed **`aws/ssm`** key, with encryption context `PARAMETER_ARN`. In other words, SSM SecureString parameters are being decrypted.

The callers are the ECS task execution roles of the six WordPress sites (`abd-wordpress-ecs-<site>-execution`). Every role starts exactly **12 tasks an hour**, which matches the EventBridge Scheduler schedules `abd-wordpress-<site>-wp-cron` at `rate(5 minutes)`. Each wp-cron run launches the site's full task definition, so the ECS agent fetches all of its secrets (about 11 SecureStrings: DB password, eight WordPress salts and keys, and two SMTP credentials) every time. Six sites × 12 runs × 24 hours × 30 days × about 11 parameters comes to about **570k Decrypts a month**, which matches the bill.

The cost is small, about $1.70/month at $0.03 per 10k requests after the 20k free tier. Options, cheapest first:
1. Run wp-cron every 15 minutes instead of every 5. That cuts requests by two-thirds (about $1.10/month), and also cuts the task launches and the matching Fargate/EC2 churn. Most of these sites don't need cron more often than that.
2. Give wp-cron its own slimmer task definition that injects only what `wp cron event run` needs (DB credentials). Salts and SMTP credentials would only be loaded if the cron job sends mail. This means more template work.
3. Bucket Keys: worth turning on for `abd-wordpress-html` for tidiness, since each nightly archive PUT currently makes its own `GenerateDataKey` call. But the volume is tiny (about 1,600 calls in 90 days), so the saving is negligible. The `aws-s3` module has no `bucket_key_enabled` argument today, so turning it on means a module change.

### Terraform change path (for the plan)

Five of the seven deletable keys are created by the shared module `abd-cloud-modules/storage/aws-s3` (`aws_kms_key.bucket`, `count = var.sse_algorithm == "aws:kms" ? 1 : 0`), and that module **hardcodes `deletion_window_in_days = 10`**. The same mechanism deleted the old abd-wordpress-access-log key `6c9db021` on 30 Nov 2026 with a 10-day window, when that bucket moved to `s3_sse_algorithm = "AES256"`.

On destroy, Terraform uses the window recorded in **state**, so getting a 30-day window takes two applies per target:
1. **Module change:** make `deletion_window_in_days` a variable defaulting to 30 (and optionally add `bucket_key_enabled`). Plan and apply on each target that owns a module key. The plan should show only an in-place update of `deletion_window_in_days` from 10 to 30. That includes `abd-wordpress-html`, whose key we keep. The change is harmless and fully reversible.
2. **Flip the bucket to SSE-S3:** set `s3_sse_algorithm = "AES256"` in the params tfvars for `abd-global/account-global/s3/access-log`, `abd-global/account-global/s3/lambda`, `abd-wordpress/account-global/s3/lambda` and `abd-wordpress/wordpress-vpc/storage/s3.training`. The plan should show the SSE configuration updated in place and `aws_kms_key.bucket[0]` destroyed, which schedules deletion with 30 days.
3. **CloudTrail bucket (`156a191c`):** `tf-templates/management/cloudtrail/s3-bucket.tf` doesn't pass `sse_algorithm` to the module, so add an `s3_sse_algorithm` variable (default `aws:kms`, so other users of the template see no change) and set it to `AES256` for `abd-global/account-global/cloudtrail`. The trails keep encrypting their logs with `ee390d0d`, because the trail's `kms_key_id` overrides the bucket default. Do the module window change (step 1) first.
4. **`b023061e` and `8134a4b3`** aren't in Terraform. Delete them with `aws kms schedule-key-deletion --pending-window-in-days 30`, run by Dave from the management account (eu-west-1 and us-east-1 respectively). Importing them only to destroy them would be throwaway work.

Rollback: during the 30-day window, `aws kms cancel-key-deletion` followed by `aws kms enable-key` restores a key unchanged. Then revert the tfvars or template commit and re-apply, which puts the bucket default back on the key (Terraform would also need `terraform import` of the restored key, because it will have left state). Switching a bucket from SSE-KMS to SSE-S3 doesn't re-encrypt existing objects, and those buckets are empty anyway. A key pending deletion refuses every cryptographic call straight away, so the 30-day window doubles as a scream test. If you want an alert, a CloudTrail metric filter on `kms:*` calls that fail with `KMSInvalidStateException` would catch any late user.

### Risks

- **Hidden readers of `156a191c`:** none found. Every object sampled in the bucket is `ee390d0d`, and the lifecycle rule has expired everything older. Risk is low. If any object encrypted with `156a191c` did exist, deleting the key would make it unreadable. Running S3 Inventory (not enabled on any bucket) or a full `list-objects` plus `head-object` sweep before the window closes would give a complete answer. Optional, given the evidence.
- **Module blast radius:** the window change in `aws-s3` touches every target that uses the module with KMS. The plan should show only `deletion_window_in_days` updates. Stop if it shows anything else.
- **The old EC2 ASG and GitHub deploy policies still name `bb72ad25`.** That's harmless while the key is kept. It's mentioned only because those resources will matter if the html bucket is ever retired.

### Doesn't match the prompt's notes

- The ~550k abd_wordpress requests come from **SSM SecureString decryption by wp-cron tasks every 5 minutes**, not S3 without Bucket Keys.
- abd_wordpress has **4 CMKs**, of which 2 can be deleted (`31d4aaa2`, `b6e2b367`). Its bucket key `bb72ad25` is in active use and also protects an SSM parameter.
- `156a191c` is still the **default encryption of the live CloudTrail bucket**. It isn't in use, but it can't simply be deleted without changing the bucket default first.
- `b023061e`'s bucket (`abd-access-log`) and the `Abscientia` key's IAM user no longer exist.
- AmG Dev and abd-training have **no** CMK charges.

### Not checked: AmG Prod, AmG Dev, abd-training (Dave to check)

AmG Prod (3 CMKs, $3/month, zero requests in Nov or Dec, which suggests they're unused), AmG Dev and abd-training. These need a role that can be assumed from the management account. The same checks (describe, policy, grants, last usage, S3 and service references) can be run once access is granted.

### Spotted on the way (outside this workstream)

- The management trail **`abd-default`** is still logging (multi-region, management events) to the bucket `abd-cloudtrail`, which **doesn't exist**. `get-trail-status` reports `LatestDeliveryError: NoSuchBucket`, and the last successful delivery was 5 Apr 2019. It records nothing useful but is the second copy of management events, so it's the likely source of the `PaidEventsRecorded` charge. Delete the trail.
- No bucket in either account has S3 server access logging enabled, so `global-abd-access-log` serves no purpose. Consider removing the bucket together with its key.

## 4. AMI report

Evidence gathered read-only on 2026-12-12 from the management account (813984516777) and abd_wordpress (800653036500). Every one of the 17 commercial regions was scanned for owned AMIs, owned snapshots, instances, volumes and EIPs. **Only eu-west-1 holds any EC2 resources in either account.** AmG (Prod), AmG (Dev) and abd-training were **not checked**: the `abd_training` profile is refused `sts:AssumeRole` and there is no profile for the AmG accounts (access pending, and Dave may close those accounts).

Two things differ from the brief:

- The management account has **17 snapshots in total**, of which **14** were created in November. The other three date from 3 Aug, 13 Sep and 22 Oct 2026. All 17 come from Packer `CreateImage` calls made as `dave.rix`.
- Billed snapshot storage is 142.8 GB-month over 30 days, which is **$7.14/month** and close to the $7.50 in the brief. The provisioned size is 436 GB, but snapshots are billed on the blocks they actually use.

### 4.1 Where the AMIs come from

| Source | Builds | Repo |
|---|---|---|
| Packer `wp-stack-ami` | `abd-wp-php83-<timestamp>` (arm64, 20 GB) | `../abd-cloud-packer/builds/wp-stack-ami` |
| Packer `tulox-image-fleet` | `poc-tulox-image-fleet-<date>-<sha>` (GPU ECS AMI, 80 GB), for the AWS Batch spot fleet (g5.2xlarge) | `../abd-cloud-packer/builds/tulox-image-fleet` |
| Packer `amazon-linux-2023`, `ubuntu-2404` | Base images, built once on 2 Nov 2026 and since deregistered | `../abd-cloud-packer/builds/` |

All builds run in the management account and share their AMIs with 800653036500 through `ami_users`. Image Builder is not used. `abd-cloud-packer` already has `make prune BUILD=<name> KEEP=3 DELETE=yes` (`scripts/prune-amis.sh`), which deregisters older AMIs **and deletes their snapshots**. It has to be run by hand.

The other running instances use public AMIs (fck-nat for the NAT, the ECS-optimised AL2023 AMI through SSM `resolve:ssm:` for the ECS hosts, and AL2023 for the bastion). No account owns them, so there's nothing to clean up.

### 4.2 AMIs owned by the management account (eu-west-1)

"Terraform resolves" means it is the AMI that `data "aws_ami" "this"` in `tf-templates/compute/ec2-asg/data-sources.tf` currently returns with `asg_ami_image_glob = "abd-wp-php83-*"`, owner 813984516777, `most_recent = true` (params `app.wordpress/app_config.tfvars:75`). The same ID is in the state at `abd-wordpress/abd-wordpress/app.wordpress/ec2-asg.tfstate`.

| AMI ID | Name | Created | Snapshot (size) | In use? |
|---|---|---|---|---|
| ami-0869aced36f358cf0 | abd-wp-php83-20261130113312 | 2026-11-30 | snap-0f5b9f900fa863eed (20 GB) | **Yes.** ASG `abd-wordpress-ec2-asg` launch template lt-0baaaf55182cf5756 v74 (the version the ASG pins and the latest), running instance i-018d66c9a1f5c53a9, Terraform resolves to it, in state |
| ami-0262b12dd540e3fc7 | abd-wp-php83-20261127140850 | 2026-11-27 | snap-0f441411b6eb77012 (20 GB) | No. LT v73 only (not default, not used by the ASG). Rollback candidate, keep (KEEP=3) |
| ami-03637d164d6cf19e0 | abd-wp-php83-20261126012124 | 2026-11-26 | snap-02653122e6de10597 (20 GB) | No. LT v72 only. Rollback candidate, keep (KEEP=3) |
| ami-0e2a90533fa8f174b | abd-wp-php83-20261125094019 | 2026-11-25 | snap-0092b66c0ed4c6ce3 (20 GB) | No. LT v71 only |
| ami-09cdbc06ca394bbf7 | abd-wp-php83-20261125092943 | 2026-11-25 | snap-0b0b06db12dea2075 (20 GB) | No |
| ami-0b8335d23a7290cd9 | abd-wp-php83-20261120140122 | 2026-11-20 | snap-041d457239cfff960 (20 GB) | No. LT v70 only |
| ami-096891d6af9cc2780 | abd-wp-php83-20261105014212 | 2026-11-05 | snap-08de60142e8a82e42 (20 GB) | No. LT v69 only |
| ami-04631ff8ca9293426 | abd-wp-php83-20261104234605 | 2026-11-04 | snap-0a9e1fcbcbbc1d293 (20 GB) | No |
| ami-09c13a69ddb1a20ee | abd-wp-php83-20261102230158 | 2026-11-02 | snap-0e2a07f3a02258d50 (20 GB) | No |
| ami-065a1e0437ee0d276 | poc-tulox-image-fleet-20261102-de821c22 | 2026-11-02 | snap-0f6f0c15a9b4a4c75 (80 GB) | **Yes.** AWS Batch compute environment `poc-tulox-image-fleet` (`imageIdOverride`, SPOT g5.2xlarge, 0 to 32 vCPU) and its launch template lt-0745ee49df14cc4a6. The Batch environment and LT are click-ops, not in Terraform |

abd_wordpress owns **no AMIs**. No account uses launch configurations. ECS capacity: cluster `abd-wordpress-cluster` has 2 container instances from ASG `abd-wordpress-ecs-hosts` (capacity provider of the same name). Its AMI comes from SSM at launch, so it doesn't depend on any owned AMI.

Older references that point nowhere:
- **lt-0baaaf55182cf5756 default version is still v30** (June 2026), which points at ami-0c08c4392c5f5a5f8. That AMI no longer exists. The ASG pins v74, so nothing breaks today, but a launch using `$Default` would fail. It costs nothing. Fix it by setting `update_default_version = true` on the launch template, or by setting the default to the current version.
- Legacy Terraform 0.11 state files hold IDs of AMIs that no longer exist: `abd-wordpress/abd-wordpress/compute/ec2-asg.tfstate` (2020, ami-0ce2a24cc1041018e) and `amg-dev/beta-amg/compute/ec2-asg.tfstate` (2019). Both are leftovers in `abd-tf-state`. I counted 85 state objects, and about 30 of them date from 2019/2020.

**Clean-up candidates (for you to action):** the 6 `abd-wp-php83` AMIs older than the newest three. That is all four from 2 to 20 Nov plus both from 25 Nov, or simply `make prune BUILD=wp-stack-ami KEEP=3 DELETE=yes`. The LT versions 69 to 71 that point at them become rollback targets that can't launch, which is acceptable.

### 4.3 Orphaned snapshots

**Management account: 7 orphaned snapshots, 176 GB provisioned.** The trail shows the cause. On **3 Nov 2026 at 01:02 to 01:03 UTC**, `dave.rix` deregistered 7 AMIs **in the console** with `deleteAssociatedSnapshots: false`, which left their snapshots behind. Each AMI ID below is in the snapshot description, and each matches one `DeregisterImage` event.

| Snapshot | Size | Created | Built for (AMI, now deregistered) | Build |
|---|---|---|---|---|
| snap-0d1cab937e7ac9dcd | 20 GB | 2026-08-03 | ami-0802a0c15654e8c87 | abd-wp-php83 (2026-08-03) |
| snap-0280d6aea794ff26d | 20 GB | 2026-09-13 | ami-096df5ad5e71a678d | abd-wp-php83-20260913132017 |
| snap-08fc374761ce5b6fe | 20 GB | 2026-10-22 | ami-0456968e10634982f | abd-wp-php83-20261022002427 |
| snap-05549a498f2206d18 | 80 GB | 2026-11-01 | ami-0bcd7b70752e076b2 | poc-tulox-image-fleet-20261101-9c216e5c (untagged) |
| snap-04a7cc791f83229d5 | 8 GB | 2026-11-02 | ami-03480f9288d5bfe0b | abd-amazon-linux-2023-20261102105626 |
| snap-048f662dc5a49a92c | 20 GB | 2026-11-02 | ami-01657899f0745e5fe | abd-wp-php83-20261102110140 |
| snap-0c1cc55e3eab18334 | 8 GB | 2026-11-02 | ami-037af833fa0d64d2e | abd-ubuntu-2404-20261102130946 |

No volume in either account was created from any of these snapshots. The management account has no volumes, and the abd_wordpress volumes all come from AWS-owned or in-use snapshots.

**abd_wordpress: 5 orphaned snapshots, 8 GB each (40 GB)**, created by `CreateImage` between Nov 2019 and Jan 2020. Their AMIs (ami-0e8ef916da5697d79, ami-036ad27c27072f753, ami-0a513791983ec9a3d, ami-028214953235c068e, ami-0ce2a24cc1041018e) no longer exist: snap-016b2ede9463ef860, snap-04dadb6cc6b9613b5, snap-0cea71fc828e2215a, snap-063127488fd23930d, snap-00505c90b19590e04. Cost: 5.25 GB-month, about **$0.26/month**.

**Expected saving.** Deleting the 7 management orphans and the 6 unused AMIs with their snapshots removes 296 of the 436 provisioned GB. Pro rata that is about **$4.50 to $5/month** of the $7.14. The real figure depends on how many blocks each snapshot uses on its own. The abd_wordpress orphans add $0.26.

**Making clean-up reversible.** Before deleting anything, create an **EC2 Recycle Bin** retention rule in each account, covering EBS snapshots and EBS-backed AMIs (for example 7 days, matching all resources or tag `ManagedBy=packer`). A deleted snapshot or deregistered AMI can then be restored for a week. During that week it's billed at the normal snapshot rate. Deregister with `aws ec2 deregister-image --image-id ... --delete-associated-snapshots`, or with the Packer `make prune` target, never with the console default.

### 4.4 Stopping the build-up: DLM won't work for these AMIs

The brief suggests a Data Lifecycle Manager AMI retention policy. **DLM can only deprecate or deregister AMIs that a DLM policy created itself.** An `IMAGE_MANAGEMENT` policy (`aws_dlm_lifecycle_policy` with `policy_type = "IMAGE_MANAGEMENT"`) snapshots tagged *instances* on a schedule. It ignores AMIs made by Packer, so it would not stop this build-up. Options, cheapest first:

1. **Prune after every build (recommended).** In `abd-cloud-packer/Makefile`, have `build` run `prune BUILD=$(BUILD) KEEP=3 DELETE=yes` once the build succeeds (and only for builds that have a prune pattern). `prune-amis.sh` already deletes snapshots and only touches available AMIs owned by the account. It needs no infrastructure and is reversible through the Recycle Bin rule above.
2. **Set `deprecate_at` in the Packer sources** (for example 90 days). Deprecation doesn't delete anything, but it hides old AMIs from `most_recent` lookups by other accounts and makes them easy to spot. It's a cheap addition to option 1.
3. **A scheduled clean-up** (EventBridge Scheduler plus a small Lambda running the same logic as `prune-amis.sh`) if builds might run from CI where nobody watches the output. It's more moving parts than this estate needs today.

If you still want DLM, it only makes sense for *instance* backups (for example the old t4g.medium host). Tag the target instances (for example `dlm:ami-backup = true`) and set `retain_rule { count = 3 }` with `deprecate_rule`. That's a separate concern from Packer AMIs.

For clean-up and reporting, Packer AMIs and their snapshots are already tagged `ManagedBy=packer`, plus `Stack=wordpress` or `OS=...` or `tulox:*`. The one exception is the deleted 2026-11-01 image-fleet AMI's snapshot, which is untagged. Keep using those tags: the Recycle Bin rule and any scheduled prune can filter on `ManagedBy=packer`.


## 5. WAF rule rationalisation

Evidence collected read-only on 2026-12-12 from abd_wordpress (800653036500), eu-west-1. Working files: `/private/tmp/claude-501/s/884211490451/scratchpad/ws5/` (ACL JSON, metrics, log analysis scripts and output, proposed rules JSON).

### 5.1 What is live

One web ACL, `abd-wordpress-alb` (REGIONAL, eu-west-1), associated with ALB `abd-wordpress-ec2-asg`. No CLOUDFRONT-scope ACLs exist in us-east-1. Managed by Terraform: template `tf-templates/security/waf`, params `abd-wordpress/wordpress-vpc/waf/waf_config.tfvars`, state `<vpc>/waf/alb`.

**Live capacity: 1,711 WCU** (confirmed with `CheckCapacity` on the live rules), which is over the 1,500 WCU included and explains the `RequestV2-Tier2` surcharge. **14 rules** (5 custom, 9 managed), which matches the billing note of 13 to 14.

| Pri | Rule | Type | WCU | Action now | Overrides / notes |
|---|---|---|---|---|---|
| 0 | allow-trusted-ips | IP set (Dave's home IP) | 1 | Allow | skips everything below |
| 1 | block-ip-list | IP set (empty) | 1 | Block | list is empty |
| 3 | allow-jetpack-xmlrpc | AND: path + Jetpack IP set + **Host regex** | 26 | Allow | amyegillin.uk, daverix.ai |
| 4 | block-xmlrpc | byte match `/xmlrpc.php` | 12 | **Block** | |
| 5 | rate-limit-logins | rate-based 100/5 min/IP on `/wp-login.php`, `/login` | 16 | Count | |
| 10 | AWSManagedRulesAmazonIpReputationList | managed | 25 | Count | |
| 11 | AWSManagedRulesAnonymousIpList | managed | 50 | Count | HostingProviderIPList=Count |
| 12 | AWSManagedRulesKnownBadInputsRuleSet | managed | 200 | Count | |
| 13 | AWSManagedRulesCommonRuleSet | managed | 700 | Count | SizeRestrictions_BODY=Count |
| 14 | AWSManagedRulesSQLiRuleSet | managed | 200 | Count | |
| 15 | AWSManagedRulesPHPRuleSet | managed | 100 | Count | |
| 16 | AWSManagedRulesWordPressRuleSet | managed | 100 | Count | |
| 17 | AWSManagedRulesLinuxRuleSet | managed | 200 | Count | |
| 18 | AWSManagedRulesUnixRuleSet | managed | 100 | Count | |

No rule has a scope-down statement. Component WCUs add up to 1,731 against 1,711 live, because CheckCapacity on a single rule carries a small overhead.

**Important: the ACL blocks almost nothing.** `managed_rules_mode = "count"`, so all nine managed groups and the rate limit only count. The only blocking rule doing any work is `block-xmlrpc` (17,494 blocks in 12 days). We are paying about $25/month mostly for monitoring.

**Logging:** WAF logs go straight to S3 bucket `aws-waf-logs-abd-wordpress` (SSE-S3, Bucket Key off, `authorization` and `cookie` redacted). The bucket holds 6,878 objects and 61 MB, about 150 MB/month. Its lifecycle (Glacier at 60 days, expire at 365) is harmless but useless: every log file is about 9 KB, and with `TransitionDefaultMinimumObjectSize = all_storage_classes_128K` nothing under 128 KB ever transitions. Cost is negligible (under $0.01/month).

### 5.2 Measurement window and method

- **The ACL is only 12 days old.** CloudWatch metrics start on 2026-11-30 and logs cover 11.9 days. The 30 to 90 day window the brief asked for doesn't exist yet.
- I used both sources:
  - **CloudWatch** per-rule and per-group-rule metrics over 90 days, daily sums.
  - **The full log set** (554,302 requests) for overlap and false-positive analysis. Every request is logged, so this is a census, not a sample.
- Because the managed groups are in count mode, every request is evaluated by every group. That gives a clean measure of what each group *would* block and of what only that group catches ("unique").

Traffic: 554k requests in 12 days, about **1.39M/month**. Of that, 32k (6%) are from the trusted IP and 17.5k are xmlrpc blocks.

### 5.3 What each group would block (12 days)

"Unique" means requests that no other group would block. These are the requests you lose by dropping that group.

| Group | Would block | Unique | Top matches (from logs) | False positives seen |
|---|---|---|---|---|
| AmazonIpReputationList | 80,985 | **47,426** | scanners: `/`, `/.env`, `/.git/config`, `/phpinfo` | none. IPDDoSList (125) is count by AWS default |
| LinuxRuleSet | 53,575 | 6,825 | LFI_URIPATH on `/.env*`, `wp-config.php` probes | none |
| CommonRuleSet | 27,156 | **16,353** | NoUserAgent (12,981), RestrictedExtensions, BadBots, GenericLFI | AhrefsBot flagged by UserAgent_BadBots (SEO crawler, see risks). SizeRestrictions_BODY hits Tulox imagery callbacks (already Count) |
| KnownBadInputsRuleSet | 26,131 | 338 | ExploitablePaths (`.env`, `.aws`), Log4J, Java deserialisation, ReactJS RCE | none |
| UnixRuleSet | 1,918 | 1,115 | 777 of the unique are `/boaform/...formSysCmd` (router exploit), 88 `/wp-plain.php` | none |
| WordPressRuleSet | 1,621 | 1,595 | `wlwmanifest.xml` probes under fake paths | none |
| SQLiRuleSet | 1,218 | 999 | SQLi scans on `wp-login.php?action=lostpassword`, plugin `admin-ajax.php` SQLi | **SQLiExtendedPatterns_BODY on `/wp-json/batch/v1`** (119 hits). All but one come from cloud-hosted IPs and look like scanning, but the block editor also uses this endpoint, so treat it as a possible false positive |
| PHPRuleSet | 1,084 | 154 | PHP RCE probes, including 3 POSTs to Tulox `/livewire-*/update` from python-requests (Livewire RCE probing: true positives) | none on roughly 28k legitimate Livewire requests |
| AnonymousIpList | 993 | 929 | mostly Tor/VPN on `/wp-login.php` | low risk, but real visitors on VPNs would be blocked site-wide |
| HostingProviderIPList (Count) | 275,855 | n/a | Sentry uptime bot on go.tulox.uk (34k), Tulox GPU workers, Stripe | would be heavy false positives if blocked; keep it in Count |
| rate-limit-logins (Count) | 4,816 over the limit | n/a | `wp-login.php` brute force: oranjj.uk, analysisbydesign.co.uk, amyegillin.uk, baltihot.co.uk; top IP 1,272 requests | none (trusted IP is exempt) |

Requests at least one managed group would block: 128,871 (23% of all traffic).

**Tulox (Laravel + Livewire; tulox.uk, `*.tulox.uk`, go.tulox.uk):** no false positives on application paths (`/admin` 75k, `/livewire-*` 29k, `/library-images`, `/broadcasting`, `/api/internal/...`). The only legitimate requests that match are the imagery job callbacks (`POST /api/internal/imagery/jobs/*`, Python-urllib from AWS IPs). They exceed body size, so SizeRestrictions_BODY must stay at Count, and they come from hosting-provider ranges, so HostingProviderIPList must stay at Count.

### 5.4 Proposed rule set

> **Superseded on 14 Dec 2026** for the regional ACL by plan.md steps 7 and 9: 11 rules, 1,361 WCU. AnonymousIpList and `block-sensitive-paths` are dropped as well, and the ACL moves to blocking now, because Tulox and WordPress share it. The table below is kept as the record of the first proposal.

One ACL definition, instantiated once per CloudFront distribution (a plan distribution can't share its web ACL; see 5.5). **Total 1,446 WCU** (1,445 on sites without Jetpack), confirmed with `CheckCapacity` on the draft JSON (`ws5/proposed.json`). That is 12 rules, which fits the Pro plan's 25-rule cap.

| Pri | Rule | WCU | Day-1 action on CloudFront | Target action | Keep / change / drop, and why |
|---|---|---|---|---|---|
| 0 | allow-trusted-ips | 1 | Allow | Allow | keep: lets Dave edit without false positives |
| 1 | block-ip-list | 1 | Block | Block | keep: the empty list is the emergency switch for blocking an IP. Drop it only on the Free plan |
| 3 | block-xmlrpc (merged) | 13 | **Block** | Block | **change:** `/xmlrpc.php` AND NOT Jetpack IP set. Two rules become one, and the Host regex goes. Regex rules need Business, and with one ACL per distribution the Host check isn't needed. Jetpack sites get the AND form, the rest a plain path block. It stays in Block from day 1: same behaviour as today, and putting it in Count would reopen about 35k spraying requests a week |
| 5 | rate-limit-logins | 16 | Count | **Block** | keep, then enforce. 12 days of data show only brute-force sources over 100 per 5 minutes |
| 6 | block-sensitive-paths (new) | 54 | Count | Block | **new:** byte-match OR on `/.env`, `/.git/`, `/.aws/`, `wp-config.php`, `*.bak`, `*.sql`. Replaces most of what only Linux caught (4,755 of 6,825), with no regex |
| 10 | AmazonIpReputationList | 25 | Count | Block | keep: largest unique coverage (47k), no false positives |
| 11 | AnonymousIpList + scope-down | 66 | Count | Block | **change:** scoped to `/wp-login.php`, `/wp-admin*`, `/login*`, so VPN and Private Relay visitors can still read the sites and order through Tulox. Keep HostingProviderIPList at Count |
| 12 | KnownBadInputsRuleSet | 200 | Count | Block | keep: cheap cover for critical RCE classes (Log4J, Java deserialisation, ReactJS RCE, Host: localhost), no false positives |
| 13 | CommonRuleSet | 700 | Count | Block | keep. Overrides: SizeRestrictions_BODY=Count (permanent: uploads and Tulox callbacks exceed the 16 KB inspection limit), CrossSiteScripting_BODY=Count until non-trusted editors have been observed. Decide on UserAgent_BadBots (Ahrefs) |
| 14 | SQLiRuleSet | 200 | Count | Block | keep (**disagrees with the brief**). WordPress plugins are the main SQLi surface, and this group catches real scans (999 unique). Override SQLiExtendedPatterns_BODY=Count until the `/wp-json/batch/v1` matches are explained |
| 15 | PHPRuleSet | 100 | Count | Block | keep: WordPress and Laravel are both PHP, and it caught real Livewire RCE probes |
| 16 | WordPressRuleSet | 100 | Count | Block | keep: 1,595 unique, no false positives |
| - | LinuxRuleSet | -200 | - | - | **drop:** the useful part is replaced by block-sensitive-paths. The rest (LFI_QUERYSTRING/HEADER, about 900) overlaps CRS GenericLFI |
| - | UnixRuleSet | -100 | - | - | **drop:** 70% of its unique matches are a router exploit for an endpoint we don't have. Neither WordPress nor Laravel passes request input to a shell |

The current-to-proposed change: 1,711 to 1,446 WCU, and 14 to 12 rules.

"Day-1 action" follows the brief's rule that anything new or changed starts in Count on the CloudFront ACL. The managed groups have never blocked here, so they also start in Count. 12 days of data are already clean for them, so a week of CloudFront metrics should be enough before switching to Block. **Exception:** block-xmlrpc keeps blocking (justified in the table).

### 5.5 CloudFront flat-rate plan: what the WAF on a plan supports

Source: [CloudFront flat-rate pricing plans](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/flat-rate-pricing-plan.html), read 2026-12-12.

| Capability | Free ($0) | Pro ($15) | Business ($200) | Effect on this rule set |
|---|---|---|---|---|
| WAF rules (custom plus AWS managed) | 5 | 25 | 50 | proposed 12 rules: **Pro or above** |
| WordPress / PHP / SQL use-case rules | no | yes | yes | three of the proposed groups need **Pro** |
| Header-based filtering | no | yes | yes | Pro |
| Regex-based filtering | no | no | yes | **current xmlrpc Host regex not allowed on Pro**, hence the merged byte-match rule |
| IP rate limiting, geo blocking | yes | yes | yes | fine |
| CAPTCHA (in WAF rules) | no | yes | yes | not used |
| Request body inspection | 16 KB | 16 KB | 64 KB | up from 8 KB on the ALB. Keep SizeRestrictions_BODY at Count |
| WAF request logs (CloudWatch Logs ingestion included) | **no** | yes | yes | Free gives metrics and sampled requests only |
| WAF log delivery to **S3** | billed | billed | billed | move logging to a CloudWatch log group `aws-waf-logs-*` with short retention (storage isn't covered, ingestion is) |
| Customer-owned rule groups | not supported | | | we use none; AWS managed groups are fine |
| Bot Control targeted, ATP, ACFP, partner rules | not supported | | | we use none |
| One web ACL per plan distribution (no sharing) | yes | | | one ACL per distribution, so the Terraform template must be instantiated per distribution |
| Blocked requests count toward the allowance | no | | | WAF in Block mode protects the allowance, which is a reason to move to Block promptly |
| WCU cap | none published for plans; 1,500 included on pay-as-you-go | | | proposed 1,446 is safe either way |

Not confirmed in the docs: whether a managed rule group counts as **one** rule toward the 5/25 cap. That is the natural reading ("including both custom rules and AWS Managed Rules"), but check it in the console when the first distribution is created.

**Free-plan variant, if any distribution goes on Free:** 5 rules, no WordPress/PHP/SQL groups, no logs.
- Suggested set: AmazonIpReputationList, CommonRuleSet (same overrides), KnownBadInputsRuleSet, rate-limit-logins, block-xmlrpc.
- This is materially weaker for WordPress sites. Free suits only low-risk or redirect-only hostnames.

### 5.6 Cross-workstream findings from the plan docs (for workstream 1)

These came up while checking WAF support. They change the workstream 1 design and need deciding before Phase 2.

1. **VPC origins are a Business-tier feature ($200/month per distribution).** Free and Pro don't include "Private origins within VPC". An internal ALB behind a VPC origin on Free/Pro plans isn't possible as the brief describes it.
2. **One apex domain per plan, and at most 3 Free plans per account.** The logs show 15 apex domains served: tulox.uk, daverix.ai, baltihot.co.uk, analysisbydesign.co.uk, oranjj.uk, blacklit.uk, amyegillin.uk, daverix.uk, jade-ladle.co.uk, abd-wp.uk, copper-karahi.co.uk, copperkarahi.co.uk, tin-fryer.co.uk, tulox.co.uk, plus rixinteriors.co.uk in params. Putting all of them on plans is 3 Free plus about 12 Pro, roughly **$180/month**, against about $44/month today for ALB plus WAF.
3. **Custom cache policies and custom origin request policies are Business and above.** Free and Pro get AWS managed policies only, which affects the WordPress cookie and `/wp-admin` no-cache design.
4. Monthly requests per apex, extrapolated from 11.9 days. Every one fits the Free 1M allowance on its own:

| Apex | Requests/month now | After proposed WAF in Block (counts toward allowance) |
|---|---|---|
| tulox.uk (incl. go., baltihot., copper-karahi.) | 618k | 595k |
| daverix.ai (incl. 1,140/day probes for cPanel-style subdomains) | 209k | 64k |
| baltihot.co.uk | 107k | 81k |
| analysisbydesign.co.uk | 67k | 53k |
| oranjj.uk | 63k | 47k |
| blacklit.uk | 52k | 28k |
| amyegillin.uk | 52k | 37k |
| daverix.uk | 41k | 30k |
| jade-ladle.co.uk | 28k | 13k |
| abd-wp.uk | 22k | 13k |
| copper-karahi.co.uk | 20k | 9k |
| copperkarahi.co.uk | 17k | 9k |
| tin-fryer.co.uk | 13k | 6k |
| tulox.co.uk | 9k | 2k |
| raw ALB IP / no host (would disappear behind CloudFront) | 71k | n/a |

   go.tulox.uk gets about 87k requests/month from Sentry uptime checks, one every ~30 s. If Tulox ends up on a plan, relaxing that interval saves allowance.

5. A pay-as-you-go option is also possible, and probably cheapest at this traffic. A single distribution can carry many apex domains, and one CLOUDFRONT web ACL can be shared. With this rule set the WAF would cost about $5 + 12 x $1 + about $1 in requests, roughly $18/month.

### 5.7 Changes possible now, on the existing regional ACL

These are independent of workstream 1, small, and each is a one-line tfvars revert. They are listed for the Phase 2 plan; nothing has been changed.

| Change | Effect | Saving | Risk |
|---|---|---|---|
| Drop LinuxRuleSet and UnixRuleSet; add block-sensitive-paths in Count | 1,711 to 1,465 WCU (estimate), 14 to 13 rules | removes the >1,500 WCU surcharge and $1/month net rule fee (about $1 to $2/month) | very low: both groups are only counting today |
| Rate limit from Count to Block | stops about 400 brute-force requests/day reaching PHP | CPU only | low: no legitimate source exceeded the limit |
| Managed groups to enforce, one or two at a time, with the overrides above | real protection instead of monitoring | none directly; fewer requests reach the origin | medium; mitigated by 12 days of clean data and per-rule overrides |

Template gaps the CloudFront ACL will need: a `scope` variable with a `us-east-1` provider alias, an optional ALB association (CloudFront attaches the ACL through the distribution's `web_acl_id`), a per-group `scope_down` and per-group mode (not one global `managed_rules_mode`), the merged xmlrpc rule without regex, and a CloudWatch Logs destination.

### 5.8 Risks

- **Short evidence window.** 12 days may miss rare legitimate requests: monthly plugin jobs, Stripe edge cases, occasional editors. Mitigation: Count first on CloudFront, then watch per-rule metrics and logs.
- **Non-trusted editors.** Only Dave's home IP is exempt. Client editors on hosted sites could trip CrossSiteScripting_BODY or SQLiExtendedPatterns_BODY (block editor and `batch/v1`). Mitigation: those two stay in Count until observed, or add each editor's IP to the trusted set.
- **AhrefsBot** is blocked by UserAgent_BadBots once CRS enforces. If SEO auditing with Ahrefs is wanted, override that rule to Count.
- **Body inspection.** Bodies over 16 KB are inspected only up to 16 KB (managed rules default to CONTINUE on oversize), so large-body attacks get through. That is better than today's 8 KB.
- **Rule-count interpretation** on plans (5.5) is unverified.
- **Flat-rate plan economics and VPC-origin tiering** (5.6) may make the planned workstream 1 design cost more than today. That needs a decision before the WAF target is fixed.

### 5.9 Mismatches with the brief

| Brief said | Found |
|---|---|
| Regional WAF ~13 to 14 rules, over 1,500 WCU | correct: 14 rules, 1,711 WCU |
| Measure 30 to 90 days of matches | the ACL is 12 days old (created about 2026-11-30); used all 12 days of logs and metrics |
| (implied) the WAF protects the sites | all managed groups and the rate limit are in **Count**; only xmlrpc blocks |
| Drop SQL rules if nothing talks SQL directly | recommend **keeping** SQLi: WordPress plugin SQLi is real and seen in the logs |
| Flat-rate plan with WAF and internal ALB via VPC origin on Free plans | VPC origins need **Business** ($200); regex rules need Business; WordPress/PHP/SQL rules need Pro; one apex per plan |
| WAF logs (location unknown) | S3 bucket `aws-waf-logs-abd-wordpress`. On a plan, S3 delivery is billed; CloudWatch Logs ingestion is included on Pro and above |

## 6. Other things costing money for no reason

Cost Explorer for 12 Nov to 12 Dec 2026 (30 days, unblended, including tax):

| Account | 30-day total | Main items |
|---|---|---|
| abd_wordpress (800653036500) | $179.42 ($16.03 of it is tax) | Batch spot g5.2xlarge $38.62, EC2 RI fees t4g.medium $30.90, ALB hours $18.14, public IPv4 $15.41, RDS RI db.t3.micro $9.67, hosted zones $9.50, EBS gp3 $8.29, WAF rules $5.17 + ACL $1.85 + WCU surcharge $0.43, S3 $4.78, CloudWatch metrics $4.38, KMS keys $4.01 + requests $1.52 |
| Analysis by Design (813984516777) | $83.97 ($5.43 tax) | **S3 Intelligent-Tiering in eu-west-2 $56.72 + monitoring $0.93**, EBS snapshots $7.14, KMS keys $5.88, CloudTrail paid management events $3.06 + data events $1.04, hosted zones $2.80 |
| AmG (Prod) (374140691354) | $5.65 | KMS keys $2.95, hosted zones $1.50, Secrets Manager $0.40 |
| abd-training (529004977577) | $0.77 | EBS gp3 7.9 GB-month ($0.69): a volume that hasn't been checked (no access) |
| AmG (Dev) (653145350609) | $0.60 | hosted zones $0.30 |

### 6.1 CloudTrail: a duplicate, broken trail in the management account

| Trail | Account | Terraform | Selectors | Status |
|---|---|---|---|---|
| `global-abd-cloudtrail` | management | Yes: `tf-templates/management/cloudtrail`, params `abd-global/account-global/cloudtrail`, state `abd-global/cloudtrail.tfstate` | Multi-region, management events All, data events for **all** S3 objects (`arn:aws:s3:::`) and **all** Lambda functions; KMS ee390d0d | Logging, delivering normally |
| `abd-default` | management | **No.** Not in any state file, untagged, created by hand before 2019 | Multi-region, management events All, data events for all S3 objects and all Lambda functions | `IsLogging = true`, but **`LatestDeliveryError: NoSuchBucket` since 2019-04-05**. Bucket `abd-cloudtrail` doesn't exist |
| `abd-wordpress-cloudtrail` | abd_wordpress | Yes: same template, params `abd-wordpress/account-global/cloudtrail` | Same selectors, delivers to `global-abd-cloudtrail` in management | Logging, delivering normally |

There's no organisation trail, although `cloudtrail.amazonaws.com` trusted access is enabled for the organisation. There are no CloudTrail Lake event data stores and no Insights.

- **Recommendation: delete the `abd-default` trail.** It's the second copy of management events (`EU-PaidEventsRecorded`, 152,768 events, **$3.06** over 30 days, plus `USE1-PaidEventsRecorded`). It also records a second, paid copy of every S3 and Lambda data event. And it has delivered nothing for over seven years, so deleting it loses no data. The saving is about **$3.50 to $4/month**. To reverse it, recreate the trail with the settings in the table. It isn't in Terraform, so delete it with `aws cloudtrail delete-trail --name abd-default` (or import it and destroy it, which is more work for no benefit).
- **eu-west-2 data events** (`EUW2-DataEventsRecorded`, 919k events, $0.92 over 30 days) come from the "all S3 objects" selector picking up the Synology Hyper Backup traffic to `abd-archive` (see 6.2). Both management trails record it. After `abd-default` is gone, consider narrowing the template's S3 data-event selector. Use `advanced_event_selector` to exclude `abd-archive` (and the trail's own bucket), or record only `readOnly = false`. That saves roughly $0.50 to $1/month. The template is shared with the abd_wordpress trail, so make the selector a variable.

### 6.2 `abd-archive` (management, eu-west-2): about $57/month and growing

The largest item in the management account. It's a **Synology Hyper Backup** target (`Synology_Backups.hbk/`, `Synology_Media.hbk/`, `Synology_Users.hbk/`): 433k objects, about **10.4 TB** in S3 Intelligent-Tiering (9.15 TB in Archive Instant Access, 0.91 TB in Infrequent Access, 0.36 TB in Frequent Access). It isn't in Terraform. It has no versioning, no lifecycle and no tags, and uses SSE-S3 with a Bucket Key. There are no incomplete multipart uploads.

**It grows by 0.5 to 0.7 TB a month** (6.0 TB in June, 9.1 TB AIA in late November), which adds about $2.50 to $3.50 to every month's bill.

This is presumably deliberate, so it isn't a "delete" item. But it is the largest lever outside abd_wordpress:
- First, check the Hyper Backup task's version rotation (Smart Recycle or a maximum number of versions) and what it includes. Steady growth suggests either no rotation or a growing media library.
- **Don't** turn on the Intelligent-Tiering Archive Access or Deep Archive Access tiers for this bucket. Those tiers need asynchronous restores, and Hyper Backup expects to read its data straight away for integrity checks, version browsing and restores. Moving cold backups to Deep Archive storage would mean a separate bucket or task designed for it.

### 6.3 Reserved Instances: affects workstreams 1 and 2

abd_wordpress has **two regional t4g.medium RIs, 3-year, No Upfront**: one from 2026-08-03 to **2029-08-02**, one from 2026-11-12 to **2029-11-11**. Their fees were $30.90 over 30 days, with utilisation at 98.6% and 100%. Regional RIs are size-flexible. The 4 normalised units cover the t4g.medium ASG host (Tulox/old WordPress host, 2 units) plus the two t4g.small ECS hosts (1 unit each) almost exactly.

When **Tulox moves off the t4g.medium ASG**, about half of this commitment (roughly $11 to $15/month) will go unused until 2029, unless the ECS hosts grow into it. For example, a third t4g.small, or moving the hosts to t4g.medium, would be covered by RIs you are paying for anyway. Plan for that when sizing the ECS capacity in workstreams 1 and 2. Don't count the t4g.medium as a saving.

The **RDS RI** (db.t3.micro MySQL, No Upfront, until 2027-09-28) matches the one running instance `abd-wordpress-mysql-20190611225202455500000001`, so that's fine. An older RDS RI has already retired.

### 6.4 Smaller items

| Item | Account | Evidence | Monthly cost | Recommendation |
|---|---|---|---|---|
| EC2 detailed monitoring on every ASG instance | abd_wordpress | `monitoring { enabled = true }` is hardcoded in `abd-cloud-modules/compute/launch-template/main.tf:55`. NAT, ECS hosts and the t4g.medium host all show `Monitoring = enabled` | about $4.40 (`EU-CW:MetricMonitorUsage`, 31 metrics) | Make it a variable that defaults to `false`. The only EC2 alarms use `StatusCheckFailed` at 60 s, and status checks are published every minute for free. Changing it creates a new LT version. Check whether `scheduled-refresh.tf` or an instance refresh would roll instances, and apply in a quiet window |
| Unused public hosted zones | management | Not delegated, no queries in 30 days: `analysemygolf.com/.co.uk/.net`, `analyzemygolf.com/.co.uk/.net` (NS, SOA and an MX only; the two registered domains use IONOS DNS), `abyd.it` (zone created by the registrar, domain no longer resolves) | 7 x $0.50 = $3.50 | Delete. They're AmG related, so this fits with closing the AmG accounts. `analysemygolf.com` and `.co.uk` are still registered in Route 53 Domains with auto-renew (Aug 2027 and Jan 2028). Decide whether to renew them |
| Management apex zone `analysisbydesign.co.uk` plus `global-abd.` and `services.` subzones | management | The public delegation of `analysisbydesign.co.uk` goes to the **abd_wordpress** zone, so these three management zones are unreachable. `common/delegate-subdomain.tf` still writes NS records into this dead zone (`acct_apex` = management) | $1.50 | Don't delete yet: the `data "aws_route53_zone" "apex"` lookup would break templates that use it. Fix `acct_apex`/apex handling first. **Any subdomain delegated through that code isn't publicly reachable today** |
| Private zone `int.services.analysisbydesign.co.uk` plus `services` VPC | management | The VPC has 0 ENIs. The zone is attached to it | $0.50 (the VPC itself is free) | Remove with `abd-global/services-vpc` if nothing is planned for it |
| Unused zones in abd_wordpress | abd_wordpress | `rixinteriors.co.uk` (delegated to IONOS, no queries), `abd.training` (delegated to Cloudflare, sequence row marked `prevent`) | $1.00 | Delete through their `hosted-sites` params once confirmed |
| Orphaned snapshots and unused AMIs | both | See 4.3 | about $5 | See 4.3 and 4.4 |
| Image-fleet runaway | abd_wordpress | Spot g5.2xlarge cost $38.62 over 30 days (32 h), mostly the 22 to 23 Nov incident (about $30) already noted in `account_config.tfvars` | n/a | Already covered by the $10/day EC2 budget alert. The Batch compute environment and LT are click-ops (`tulox:managed-by=clickops`) |
| Incomplete multipart uploads | abd_wordpress | `abd-wordpress-html` has 23 from Jan 2020. Its only lifecycle rule has no `AbortIncompleteMultipartUpload` | Probably cents (size not measured) | Add `abort_incomplete_multipart_upload { days_after_initiation = 7 }` to the storage/object template |
| Old Terraform state | management (`abd-tf-state`) | About 30 Terraform 0.11 state files from 2019/2020 (amg-dev, amg-prod, old abd-wordpress compute/database) | Pennies | Archive them under a `legacy/` prefix. The `amg-prod/*` state shows the source of AmG Prod's 3 KMS keys: `aws_kms_key.bucket` in `cloudtrail`, `object-store/access-log` and `object-store/lambda` (useful for workstream 3). It also shows an Aurora Serverless cluster and VPC with `aws_eip.nat`. AmG costs show neither is still running |
| Bastion | abd_wordpress | t3.micro stopped, 8 GB gp3 | $0.64 | Expected. Keep |

Checked and found clean: no unattached EBS volumes or EIPs in either account, no NAT Gateways, no interface endpoints (S3 gateway endpoints exist in both VPCs), GuardDuty/Security Hub/Inspector not enabled, AWS Config recording in management at under $0.20/month, every ECR repository has a lifecycle policy, all CloudWatch log groups except the empty `/aws/batch/job` have retention, and only one load balancer exists.

Related to workstreams 1 and 2: the public ALB `abd-wordpress-ec2-asg` holds three EIPs (34.247.0.78, 34.250.227.202 and 52.208.210.113, one ENI per AZ). The apex `analysisbydesign.co.uk` resolves straight to those three addresses.


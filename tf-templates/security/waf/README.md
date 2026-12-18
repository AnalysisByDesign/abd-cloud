# template: security/waf

A regional AWS WAF web ACL attached to an existing Application Load Balancer, with its logs delivered to a shared S3 log bucket.

## Resources Provisioned

- **Web ACL**, associated with the ALB named in `alb_name`. Rules, in evaluation order:
  - `allow-trusted-ips` (only when `trusted_ips` is set): those addresses skip every other rule.
  - `block-ip-list`: the `-blocked` IP set. It always exists, so an address can be added without a structural change.
  - `block-countries` (only when `blocked_countries` is set): a geo match on ISO country codes.
  - `allow-jetpack-xmlrpc` (only when `xmlrpc_allowed_ips` and `xmlrpc_allowed_hosts` are set): `xmlrpc.php` from Jetpack's published ranges, on the sites that run Jetpack.
  - `block-xmlrpc`: every other `xmlrpc.php` request (`xmlrpc_action`, block by default).
  - `rate-limit-logins`: a per-IP limit over 5 minutes on `rate_limit_paths` (`rate_limit_action`, count by default).
  - The AWS managed rule groups in `managed_rule_groups`. With `managed_rules_mode = "count"` they only count, for tuning; `enforce` makes them block. Rules listed in a group's `count_rules` stay in count mode either way.
- **Logging**: the web ACL logs straight to `log_bucket`, which WAF requires to be named `aws-waf-logs-*`. Create it with `storage/object` and the `waf-log-delivery.tpl.json` policy, so WAF has no need to edit the bucket policy itself. Logs land gzipped, in 5 minute files, at `AWSLogs/<account>/WAFLogs/<region>/<web_acl_name>/YYYY/MM/DD/HH/mm/`. The `cookie` and `authorization` headers are redacted from the logs.

## Notes

- **Request bodies**: on an ALB, WAF inspects only the first 8 KB of a request body. The Common rule set's `SizeRestrictions_BODY` blocks anything larger (uploads, block-editor saves), so keep it in `count_rules`.
- **Jetpack's ranges** change from time to time. The source is https://jetpack.com/ips-v4.txt.
- **Cost** (eu-west-1): $5 a month for the web ACL, $1 a month per rule or managed rule group, and $0.60 per million requests up to 1,500 WCU ($0.80 to 2,000 WCU). Log delivery to S3 is billed as CloudWatch vended logs, about $0.25 per GB.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | ~> 1.15.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | ~> 6.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | 6.74.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [aws_wafv2_ip_set.blocked](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/wafv2_ip_set) | resource |
| [aws_wafv2_ip_set.trusted](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/wafv2_ip_set) | resource |
| [aws_wafv2_ip_set.xmlrpc_allowed](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/wafv2_ip_set) | resource |
| [aws_wafv2_web_acl.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/wafv2_web_acl) | resource |
| [aws_wafv2_web_acl_association.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/wafv2_web_acl_association) | resource |
| [aws_wafv2_web_acl_logging_configuration.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/wafv2_web_acl_logging_configuration) | resource |
| [aws_lb.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/lb) | data source |
| [aws_vpc.vpc](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/vpc) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_account_name"></a> [account\_name](#input\_account\_name) | n/a | `string` | n/a | yes |
| <a name="input_acct_target"></a> [acct\_target](#input\_acct\_target) | Target AWS account to build infrastructure into | `string` | n/a | yes |
| <a name="input_acct_target_role"></a> [acct\_target\_role](#input\_acct\_target\_role) | Role in target account to assume when building infrastructure | `string` | `"terraform"` | no |
| <a name="input_alb_name"></a> [alb\_name](#input\_alb\_name) | Name of the existing ALB to associate the web ACL with | `string` | n/a | yes |
| <a name="input_blocked_countries"></a> [blocked\_countries](#input\_blocked\_countries) | ISO 3166-1 alpha-2 country codes always blocked. Empty creates no rule | `list(string)` | `[]` | no |
| <a name="input_blocked_ips"></a> [blocked\_ips](#input\_blocked\_ips) | IPv4 CIDRs always blocked. The IP set exists even when empty, so addresses can be added later | `list(string)` | `[]` | no |
| <a name="input_common_tag_component"></a> [common\_tag\_component](#input\_common\_tag\_component) | n/a | `string` | n/a | yes |
| <a name="input_common_tag_environment"></a> [common\_tag\_environment](#input\_common\_tag\_environment) | n/a | `string` | n/a | yes |
| <a name="input_common_tag_owner"></a> [common\_tag\_owner](#input\_common\_tag\_owner) | n/a | `string` | n/a | yes |
| <a name="input_common_tag_project"></a> [common\_tag\_project](#input\_common\_tag\_project) | n/a | `string` | n/a | yes |
| <a name="input_common_tag_subsystem"></a> [common\_tag\_subsystem](#input\_common\_tag\_subsystem) | n/a | `string` | n/a | yes |
| <a name="input_log_bucket"></a> [log\_bucket](#input\_log\_bucket) | Existing S3 bucket the WAF logs are delivered to. WAF requires the name to start with aws-waf-logs- | `string` | n/a | yes |
| <a name="input_managed_rule_groups"></a> [managed\_rule\_groups](#input\_managed\_rule\_groups) | AWS managed rule groups, in evaluation order (priority). mode overrides managed\_rules\_mode for one group (count or enforce), so groups can move to blocking one at a time. count\_rules lists rules inside a group that only ever count, even in enforce mode (false positives) | <pre>list(object({<br/>    name        = string<br/>    priority    = number<br/>    mode        = optional(string)<br/>    count_rules = optional(list(string), [])<br/>  }))</pre> | `[]` | no |
| <a name="input_managed_rules_mode"></a> [managed\_rules\_mode](#input\_managed\_rules\_mode) | count: AWS managed rule groups only count matches (for tuning). enforce: they block | `string` | `"count"` | no |
| <a name="input_management_ingress_locations"></a> [management\_ingress\_locations](#input\_management\_ingress\_locations) | List of CIDR ranges for private ingress to resources | `list(string)` | `[]` | no |
| <a name="input_public_apex_domain"></a> [public\_apex\_domain](#input\_public\_apex\_domain) | The public search domain suffix to create a zone for | `string` | n/a | yes |
| <a name="input_public_sub_domain"></a> [public\_sub\_domain](#input\_public\_sub\_domain) | The public search domain prefix to create a zone for | `string` | `""` | no |
| <a name="input_public_sub_domains"></a> [public\_sub\_domains](#input\_public\_sub\_domains) | A list of public search domain prefix to create zones for | `list(string)` | `[]` | no |
| <a name="input_rate_limit"></a> [rate\_limit](#input\_rate\_limit) | Requests per IP in 5 minutes to the login paths before the rate limit rule matches | `number` | `100` | no |
| <a name="input_rate_limit_action"></a> [rate\_limit\_action](#input\_rate\_limit\_action) | Action when an IP passes rate\_limit on the login paths: block or count | `string` | `"count"` | no |
| <a name="input_rate_limit_paths"></a> [rate\_limit\_paths](#input\_rate\_limit\_paths) | URI path prefixes (lower case) the rate limit applies to. At least two | `list(string)` | <pre>[<br/>  "/wp-login.php",<br/>  "/login"<br/>]</pre> | no |
| <a name="input_redacted_headers"></a> [redacted\_headers](#input\_redacted\_headers) | Request headers (lower case) kept out of the WAF logs | `list(string)` | <pre>[<br/>  "authorization",<br/>  "cookie"<br/>]</pre> | no |
| <a name="input_target_region"></a> [target\_region](#input\_target\_region) | The default region to build infrastructure in | `string` | `"eu-west-1"` | no |
| <a name="input_trusted_ips"></a> [trusted\_ips](#input\_trusted\_ips) | IPv4 CIDRs allowed straight through, skipping every other rule (e.g. the home office). Empty creates no rule | `list(string)` | `[]` | no |
| <a name="input_vpc_cidr"></a> [vpc\_cidr](#input\_vpc\_cidr) | The VPC CIDR range to extract | `string` | `""` | no |
| <a name="input_vpc_id"></a> [vpc\_id](#input\_vpc\_id) | The VPC id to extract | `string` | `""` | no |
| <a name="input_web_acl_name"></a> [web\_acl\_name](#input\_web\_acl\_name) | Name of the web ACL. Also names its IP sets and metrics | `string` | n/a | yes |
| <a name="input_xmlrpc_action"></a> [xmlrpc\_action](#input\_xmlrpc\_action) | What to do with requests for xmlrpc.php that are not allowed Jetpack traffic: block or count | `string` | `"block"` | no |
| <a name="input_xmlrpc_allowed_hosts"></a> [xmlrpc\_allowed\_hosts](#input\_xmlrpc\_allowed\_hosts) | Apex domains whose xmlrpc.php the allowed IPs may call (www. is matched too). Empty blocks xmlrpc.php everywhere | `list(string)` | `[]` | no |
| <a name="input_xmlrpc_allowed_ips"></a> [xmlrpc\_allowed\_ips](#input\_xmlrpc\_allowed\_ips) | IPv4 CIDRs allowed to call xmlrpc.php on xmlrpc\_allowed\_hosts (Jetpack's published ranges, https://jetpack.com/ips-v4.txt) | `list(string)` | `[]` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_associated_alb_arn"></a> [associated\_alb\_arn](#output\_associated\_alb\_arn) | ARN of the load balancer the web ACL protects |
| <a name="output_blocked_ip_set_arn"></a> [blocked\_ip\_set\_arn](#output\_blocked\_ip\_set\_arn) | ARN of the IP set of always-blocked addresses |
| <a name="output_log_location"></a> [log\_location](#output\_log\_location) | Where the WAF logs land |
| <a name="output_web_acl_arn"></a> [web\_acl\_arn](#output\_web\_acl\_arn) | ARN of the web ACL |
| <a name="output_web_acl_capacity"></a> [web\_acl\_capacity](#output\_web\_acl\_capacity) | WCUs the web ACL uses. Above 1500, the per-request price steps up |
<!-- END_TF_DOCS -->

# template: compute/ci-runners

Overflow CI runners on the ECS cluster (tulox#2403). The mini `abd-dev-001` stays the primary; these take jobs only when its queue is long. Params target: `wordpress-vpc/ci.runners`. The hosts are `wordpress-vpc/ci.hosts` (`compute/ec2-asg`, Spot, zero to four), joined to the cluster by the `ci-hosts` capacity provider in `app.ecs`.

## Resources Provisioned

- **Runner task definition**: the runner and a privileged Docker engine sharing one network, placed only on hosts with the `ci-host` attribute. Not a service: `abd-fleet-trigger` on the mini starts one task per waiting job with `RunTask`. A task runs one job and exits, or exits if no job reaches it in `idle_exit_seconds`.
- **Shared MySQL**: a daemon service, one per CI host, reached through a socket in `/run/abd-ci-mysql` on the host. It makes its own password at each start and leaves it in `password` beside the socket.
- **Execution role** for ECS. The tasks have no role, so jobs get no AWS credentials from them.
- **IAM user for the mini's trigger**: may start this task family on this cluster and count tasks. Make its key by hand.
- **Log group** `/ecs/<vpc>/<name>`, and a **daily budget** on the hosts' instance types.

## Notes

- **The GitHub App key stays on the mini** (Dave, 2026-12-29). Jobs share their task and its privileged engine, so a key here would be readable by any job. The trigger registers each runner and passes the single-use registration by overriding `ACTIONS_RUNNER_JITCONFIG` on the `runner` container. `DescribeTasks` and CloudTrail show overrides, so treat those as sensitive until the job ends. All overrides in one call must fit in 8192 characters, so start one task per call.
- **A runner that exits unused** stays registered on GitHub, offline, until the trigger or GitHub removes it.
- **Apply order**: `ci.hosts`, then `app.ecs` (which creates the capacity provider once the host group exists), then this. Nothing runs, and hosts cost nothing, until a task is started.
- **Apply this only with no runners up.** A change to MySQL restarts it on every host at once and breaks the tests using it (it did on 2026-12-30). Stop `abd-aws-runners keep`, wait until `abd-aws-runners status` says there are none, then apply.
- **Runners by hand**, until the trigger exists: `scripts/abd-aws-runners/abd-aws-runners`.
- **Memory on an `m9g.large` or `m7g.large`** (about 7.4 GiB for tasks): two runners at 2560 + 256 MiB reserved and MySQL at 1024 MiB come to 6656 MiB.
- **Spot only.** An Auto Scaling group does not fall back to On-Demand. With no Spot capacity, tasks wait and the mini carries on.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | ~> 1.15.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | ~> 6.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | 6.75.0 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_log_group"></a> [log\_group](#module\_log\_group) | ../../../../abd-cloud-modules/monitoring/cloudwatch/group | n/a |
| <a name="module_mysql"></a> [mysql](#module\_mysql) | ../../../../abd-cloud-modules/compute/ecs/service | n/a |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_budgets_budget.ci_hosts](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/budgets_budget) | resource |
| [aws_ecs_task_definition.mysql](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ecs_task_definition) | resource |
| [aws_ecs_task_definition.runner](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ecs_task_definition) | resource |
| [aws_iam_role.execution](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.execution](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy_attachment.execution_ecr_pull](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_user.trigger](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_user) | resource |
| [aws_iam_user_policy.trigger](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_user_policy) | resource |
| [aws_security_group.runner](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_vpc_security_group_egress_rule.runner](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_egress_rule) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_ecs_cluster.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ecs_cluster) | data source |
| [aws_iam_policy.ecr_pull](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy) | data source |
| [aws_iam_policy_document.ecs_tasks_assume](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.execution](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.trigger](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_sns_topic.alerts](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/sns_topic) | data source |
| [aws_subnet.app](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/subnet) | data source |
| [aws_vpc.vpc](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/vpc) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_account_name"></a> [account\_name](#input\_account\_name) | n/a | `string` | n/a | yes |
| <a name="input_acct_target"></a> [acct\_target](#input\_acct\_target) | Target AWS account to build infrastructure into | `string` | n/a | yes |
| <a name="input_acct_target_role"></a> [acct\_target\_role](#input\_acct\_target\_role) | Role in target account to assume when building infrastructure | `string` | `"terraform"` | no |
| <a name="input_alerts_topic_name"></a> [alerts\_topic\_name](#input\_alerts\_topic\_name) | SNS topic for the budget alert (set account-wide by the account template params) | `string` | n/a | yes |
| <a name="input_budget_daily_limit"></a> [budget\_daily\_limit](#input\_budget\_daily\_limit) | Alert when one day of the CI hosts' instance types costs more than this many USD | `number` | n/a | yes |
| <a name="input_budget_instance_types"></a> [budget\_instance\_types](#input\_budget\_instance\_types) | Instance types the budget counts; the types ci.hosts runs | `list(string)` | n/a | yes |
| <a name="input_cluster_name"></a> [cluster\_name](#input\_cluster\_name) | ECS cluster the CI hosts belong to | `string` | n/a | yes |
| <a name="input_common_tag_component"></a> [common\_tag\_component](#input\_common\_tag\_component) | n/a | `string` | n/a | yes |
| <a name="input_common_tag_environment"></a> [common\_tag\_environment](#input\_common\_tag\_environment) | n/a | `string` | n/a | yes |
| <a name="input_common_tag_owner"></a> [common\_tag\_owner](#input\_common\_tag\_owner) | n/a | `string` | n/a | yes |
| <a name="input_common_tag_project"></a> [common\_tag\_project](#input\_common\_tag\_project) | n/a | `string` | n/a | yes |
| <a name="input_common_tag_subsystem"></a> [common\_tag\_subsystem](#input\_common\_tag\_subsystem) | n/a | `string` | n/a | yes |
| <a name="input_dind_image"></a> [dind\_image](#input\_dind\_image) | Full image reference of the Docker engine beside each runner | `string` | n/a | yes |
| <a name="input_dind_memory"></a> [dind\_memory](#input\_dind\_memory) | Docker engine memory limit in MiB. Above what is reserved, so a job can still start its own containers | `number` | `1280` | no |
| <a name="input_dind_memory_reservation"></a> [dind\_memory\_reservation](#input\_dind\_memory\_reservation) | Docker engine memory reserved in MiB; about 20 MiB is used when a job starts no containers | `number` | `256` | no |
| <a name="input_ecr_pull_policy_name"></a> [ecr\_pull\_policy\_name](#input\_ecr\_pull\_policy\_name) | Managed policy that allows image pulls | `string` | `"ecr-pull-abd"` | no |
| <a name="input_idle_exit_seconds"></a> [idle\_exit\_seconds](#input\_idle\_exit\_seconds) | Seconds a runner waits for a job before its task exits (the mini may have taken it) | `number` | `300` | no |
| <a name="input_log_retention_days"></a> [log\_retention\_days](#input\_log\_retention\_days) | Days to keep the logs | `number` | `30` | no |
| <a name="input_management_ingress_locations"></a> [management\_ingress\_locations](#input\_management\_ingress\_locations) | List of CIDR ranges for private ingress to resources | `list(string)` | `[]` | no |
| <a name="input_mysql_buffer_pool"></a> [mysql\_buffer\_pool](#input\_mysql\_buffer\_pool) | Shared MySQL InnoDB buffer pool | `string` | `"512M"` | no |
| <a name="input_mysql_image"></a> [mysql\_image](#input\_mysql\_image) | Full image reference of the shared MySQL | `string` | n/a | yes |
| <a name="input_mysql_memory"></a> [mysql\_memory](#input\_mysql\_memory) | Shared MySQL memory in MiB, reserved and enforced | `number` | `1024` | no |
| <a name="input_mysql_stale_hours"></a> [mysql\_stale\_hours](#input\_mysql\_stale\_hours) | Age at which a job's schema counts as left behind | `number` | `6` | no |
| <a name="input_mysql_wait_seconds"></a> [mysql\_wait\_seconds](#input\_mysql\_wait\_seconds) | Seconds a runner waits for its host's MySQL before taking a job without it. A new host needs time to pull the image | `number` | `180` | no |
| <a name="input_name"></a> [name](#input\_name) | Name of the runner tasks and their resources, without the VPC prefix (e.g. ci-runner) | `string` | n/a | yes |
| <a name="input_private_app_subnets"></a> [private\_app\_subnets](#input\_private\_app\_subnets) | CIDR blocks of the subnets the runner tasks use | `list(string)` | n/a | yes |
| <a name="input_public_apex_domain"></a> [public\_apex\_domain](#input\_public\_apex\_domain) | The public search domain suffix to create a zone for | `string` | n/a | yes |
| <a name="input_public_sub_domain"></a> [public\_sub\_domain](#input\_public\_sub\_domain) | The public search domain prefix to create a zone for | `string` | `""` | no |
| <a name="input_public_sub_domains"></a> [public\_sub\_domains](#input\_public\_sub\_domains) | A list of public search domain prefix to create zones for | `list(string)` | `[]` | no |
| <a name="input_runner_image"></a> [runner\_image](#input\_runner\_image) | Full image reference of the runner | `string` | n/a | yes |
| <a name="input_runner_memory"></a> [runner\_memory](#input\_runner\_memory) | Runner container memory in MiB, reserved and enforced (the mini's slot cap) | `number` | `2560` | no |
| <a name="input_target_region"></a> [target\_region](#input\_target\_region) | The default region to build infrastructure in | `string` | `"eu-west-1"` | no |
| <a name="input_vpc_cidr"></a> [vpc\_cidr](#input\_vpc\_cidr) | The VPC CIDR range to extract | `string` | `""` | no |
| <a name="input_vpc_id"></a> [vpc\_id](#input\_vpc\_id) | The VPC id to extract | `string` | `""` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_security_group_id"></a> [security\_group\_id](#output\_security\_group\_id) | Security group for the runner tasks |
| <a name="output_subnet_ids"></a> [subnet\_ids](#output\_subnet\_ids) | Subnets for the runner tasks |
| <a name="output_task_definition_family"></a> [task\_definition\_family](#output\_task\_definition\_family) | Runner task family; RunTask uses its latest revision |
| <a name="output_trigger_user_name"></a> [trigger\_user\_name](#output\_trigger\_user\_name) | IAM user for the mini's trigger; its access key is made by hand |
<!-- END_TF_DOCS -->

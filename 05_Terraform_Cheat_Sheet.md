# Terraform + Akamai DNS — Cheat Sheet

```bash
# ---------- Workflow ----------
terraform init [-upgrade] [-reconfigure] [-backend-config=prod.hcl]
terraform fmt -recursive [-check]
terraform validate
terraform plan [-out=tfplan] [-var k=v] [-var-file=prod.tfvars] [-refresh-only] [-destroy] [-detailed-exitcode]
terraform apply [tfplan] [-auto-approve] [-replace=ADDR] [-parallelism=5] [-lock-timeout=5m]
terraform destroy [-target=ADDR]
terraform output [-raw|-json] [NAME]
terraform console
terraform test [-filter=tests/x.tftest.hcl]
terraform graph | dot -Tpng > graph.png
terraform providers ; terraform version

# ---------- State ----------
terraform state list
terraform state show 'ADDR'
terraform state mv 'OLD' 'NEW'
terraform state rm 'ADDR'
terraform state pull > backup.tfstate ; terraform state push backup.tfstate
terraform force-unlock LOCK_ID
terraform import ADDR ID                         # legacy; prefer import {} blocks
terraform plan -generate-config-out=generated.tf # with import {} blocks

# ---------- Workspaces ----------
terraform workspace list | new NAME | select NAME | show

# ---------- Debug ----------
TF_LOG=DEBUG TF_LOG_PATH=./tf.log terraform plan
TF_LOG_PROVIDER=DEBUG terraform apply
```

## HCL snippets
```hcl
for_each = var.records                                   # each.key / each.value
count    = var.enabled ? 1 : 0                           # one(res[*].attr)
name     = each.value.name == "@" ? var.zone : "${each.value.name}.${var.zone}"
[for k, r in var.records : r.name if r.type == "A"]
{ for k, r in var.records : k => r.ttl }
flatten([for r in values(var.records) : r.targets])
moved   { from = A  to = B }
import  { to = ADDR  id = "ID" }
removed { from = ADDR  lifecycle { destroy = false } }
lifecycle { prevent_destroy = true  create_before_destroy = true  ignore_changes = [x] }
validation { condition = contains(["A","CNAME"], var.t)  error_message = "..." }
```

## Akamai DNS quick reference
| Item | Value |
|--|--|
| Provider | `source = "akamai/akamai"`, `version = "~> 12.0"` |
| Auth | `~/.edgerc` → `[section]` with `client_secret`, `host`, `access_token`, `client_token` |
| Zone | `akamai_dns_zone { contract, group, zone, type = "primary"/"secondary"/"alias", comment, sign_and_serve }` |
| Record | `akamai_dns_record { zone, name = FQDN, recordtype, ttl, target = [..] }` |
| MX target | `"10 mx1.example.com."` |
| TXT target | `"\"v=spf1 -all\""` |
| CAA target | `"0 issue \"letsencrypt.org\""` |
| SRV | `priority`, `weight`, `port` fields + `target` |
| Apex → CDN | `recordtype = "AKAMAICDN"`, `target = ["example.com.edgekey.net"]` (no trailing dot) |
| Name servers for registrar | `data "akamai_authorities_set" { contract = ... }` |
| Import IDs | zone `example.com`; record `example.com#www.example.com#CNAME` |
| Export existing | `akamai terraform export-zone --resources example.com` → `--createconfig --importscript` |
| Edge hostnames | `*.edgesuite.net` → akamai.net ; `*.edgekey.net` → akamaiedge.net |
| GTM | `akamai_gtm_domain` (`*.akadns.net`), `_datacenter`, `_property` |

## DNS verification
```bash
dig NS example.com +short                         # who is authoritative
dig @a1-1.akam.net www.example.com +norecurse     # authoritative answer (use your zone's NS)
dig @8.8.8.8 www.example.com +noall +answer       # public resolver + remaining TTL
dig www.example.com +trace                        # delegation path
dig example.com SOA +short                        # serial
dig example.com DNSKEY +dnssec ; dig example.com DS
curl -sI https://www.example.com                  # is the CDN serving it?
```

## Error → fix
| Error | Fix |
|--|--|
| `provider named registry.terraform.io/hashicorp/akamai` | Add `required_providers { akamai = { source = "akamai/akamai" } }` to the module |
| `no available releases match the given constraints` | Fix the version constraint / `init -upgrade` |
| `Error acquiring the state lock` | Wait / find the owner / `force-unlock` only if dead |
| `Invalid for_each argument` | Keys must be known at plan time |
| `Duplicate object key` | Duplicate entry; dedupe or use `...` grouping |
| `Cycle:` | Remove a circular reference |
| `error reading Akamai EdgeGrid configuration` | Wrong `.edgerc` path/section |
| Akamai 400 "not valid service consumer token" | Wrong/invalid credentials or host |
| Akamai 401/403 | Clock skew / API client permissions or group access |
| Plan `-/+` on records after a refactor | `moved` blocks |
| Plan wants to change a record you didn't touch | Drift → `plan -refresh-only`, reconcile into code |

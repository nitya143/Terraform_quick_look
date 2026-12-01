# Terraform + Akamai Edge DNS — Learning Guide

Working code for everything here: [examples/akamai-edge-dns](./examples/akamai-edge-dns/) (validated and tested with Terraform 1.17 and akamai provider 12.0) and [examples/local-practice](./examples/local-practice/) (runs without an Akamai account).

---

## Part A — Terraform fundamentals

### 1. What is Terraform?
Terraform (HashiCorp) is an **Infrastructure as Code (IaC)** tool. You describe infrastructure in **HCL** files and Terraform makes the real world match them by calling provider APIs.

- **Declarative**: you say *what* you want, not the steps.
- **Provider-based**: AWS, Azure, GCP, Kubernetes, OpenStack, **Akamai**, Linode, Cloudflare, Vault…
- **Stateful**: it records what it created in a **state file**, so it can compute a diff.
- **Plan before apply**: you see the exact changes before they happen.
- **OpenTofu** is the open-source fork (after HashiCorp moved to the BSL licence in 2023). Same syntax and workflow.

Terraform vs Ansible (you know Ansible):
| | Terraform | Ansible |
|--|--|--|
| Main use | Provisioning infrastructure (create/update/delete resources) | Configuring servers, app deployment |
| Style | Declarative | Procedural tasks (mostly idempotent modules) |
| State | State file, knows what it owns | Stateless (checks each run) |
| Deletion | Remove from code → destroyed | Must write a task with `state: absent` |
| Agent | None (API calls) | None (SSH) |

They're often combined: Terraform builds VMs/DNS/LBs, Ansible configures what runs inside.

### 2. Core workflow
```
 write .tf ──► terraform init ──► terraform plan ──► terraform apply ──► (terraform destroy)
                 │                   │                   │
                 │ downloads         │ refresh state +    │ executes the plan,
                 │ providers/modules │ compute diff       │ updates state
                 │ sets up backend   │ (+ create, ~ update, - destroy, -/+ replace)
```
- `terraform fmt` – format code. `terraform validate` – syntax and type check (no API calls).
- `terraform plan -out=tfplan` then `terraform apply tfplan` – guarantees you apply exactly what was reviewed (best practice in CI).
- `.terraform.lock.hcl` – pins provider versions and checksums. **Commit it.**

### 3. Building blocks
```hcl
terraform {                              # settings
  required_version = ">= 1.5.0"
  required_providers {
    akamai = { source = "akamai/akamai", version = "~> 12.0" }
  }
  backend "s3" { ... }                   # where state lives
}

provider "akamai" {                      # how to talk to the API
  edgerc         = "~/.edgerc"
  config_section = "default"
}

variable "zone_name" {                   # input
  type        = string
  description = "DNS zone"
  validation {
    condition     = !endswith(var.zone_name, ".")
    error_message = "No trailing dot."
  }
}

locals {                                 # computed helper values
  fqdn = "www.${var.zone_name}"
}

data "akamai_contract" "this" {          # READ something that already exists
  group_name = "My Group"
}

resource "akamai_dns_record" "www" {     # CREATE/MANAGE something
  zone       = var.zone_name
  name       = local.fqdn
  recordtype = "CNAME"
  ttl        = 300
  target     = ["www.example.com.edgekey.net."]
}

output "www_fqdn" {                      # print / expose to other configs
  value = akamai_dns_record.www.name
}
```
- **Resource address**: `akamai_dns_record.www`; inside a module `module.records.akamai_dns_record.this["www-cname"]`.
- **Version constraints**: `= 1.2.3` exact, `>= 1.2`, `~> 12.0` means ≥ 12.0 and < 13.0, `~> 12.0.1` means ≥ 12.0.1 and < 12.1.0.

### 4. Variables: types and precedence
Types: `string`, `number`, `bool`, `list(...)`, `set(...)`, `map(...)`, `object({...})`, `tuple([...])`, `any`. `optional(type, default)` inside objects.

Precedence, **lowest to highest**:
1. `default` in the variable block
2. Environment variables `TF_VAR_name`
3. `terraform.tfvars`, then `terraform.tfvars.json`
4. `*.auto.tfvars` / `*.auto.tfvars.json` (alphabetical order)
5. `-var` and `-var-file` on the command line (in the order given)

`sensitive = true` hides a value in plan output. It is **still stored in plain text in state**.

### 5. Expressions you must know
```hcl
# count – N copies, addressed by index [0], [1]...
resource "x" "a" { count = var.enabled ? 1 : 0 }

# for_each – one per map key / set item, addressed by key ["www"]
resource "akamai_dns_record" "this" {
  for_each   = var.records
  name       = each.value.name == "@" ? var.zone : "${each.value.name}.${var.zone}"
  ...
}

# for expressions
locals {
  names    = [for k, r in var.records : r.name]
  by_type  = { for k, r in var.records : k => r if r.type == "A" }
  all      = flatten([for r in var.records : r.targets])
}

# dynamic blocks – repeat nested blocks
dynamic "tsig_key" {
  for_each = var.tsig == null ? [] : [var.tsig]
  content {
    name      = tsig_key.value.name
    algorithm = tsig_key.value.algorithm
    secret    = tsig_key.value.secret
  }
}
```
**count vs for_each (classic question):** with `count`, removing an item in the middle shifts indexes, so Terraform destroys and re-creates everything after it. With DNS that means **deleting and re-adding live records**. `for_each` uses stable keys, so only the removed item is affected. Use `for_each` for anything with identity.

Useful functions: `lookup`, `merge`, `concat`, `flatten`, `toset`, `keys/values`, `contains`, `length`, `join/split`, `format`, `replace`, `trimsuffix`, `endswith`, `cidrsubnet`, `cidrhost`, `templatefile`, `jsonencode/yamldecode`, `try`, `can`, `coalesce`.

### 6. Dependencies
- **Implicit**: referencing `akamai_dns_zone.this.zone` makes the record wait for the zone. Preferred.
- **Explicit**: `depends_on = [akamai_dns_zone.this]` when there's no attribute reference.
- Terraform builds a **DAG** and creates independent resources in parallel (`-parallelism=10` default). `terraform graph` shows it.

### 7. Lifecycle meta-argument
```hcl
lifecycle {
  prevent_destroy       = true          # any plan that destroys this fails
  create_before_destroy = true          # new one first, then delete old (zero downtime)
  ignore_changes        = [comment]     # don't fight changes made outside Terraform
  replace_triggered_by  = [terraform_data.version]
  precondition  { condition = ..., error_message = ... }
  postcondition { condition = ..., error_message = ... }
}
```

### 8. State — the most important topic
- State maps **your code ↔ real resource IDs** and stores attributes. Without it Terraform doesn't know what it owns.
- Default `terraform.tfstate` locally. **Teams must use a remote backend with locking**: S3 (`use_lockfile = true` in recent versions, or a DynamoDB table in older setups), Azure Blob, GCS, Terraform Cloud/HCP, Consul, PostgreSQL…
- **Locking** stops two people applying at the same time and corrupting state.
- State can contain **secrets** (passwords, TSIG keys) → encrypt the backend, restrict access, never commit it to Git.
- **Refresh** (part of plan): reads real resources to detect **drift** (changes made outside Terraform, e.g. someone edited DNS in Akamai Control Center).

State commands:
```bash
terraform state list
terraform state show 'module.records.akamai_dns_record.this["www-cname"]'
terraform state mv  <old_address> <new_address>   # rename without destroy (or use a moved block)
terraform state rm  <address>                     # stop managing (does NOT delete the real resource)
terraform state pull > backup.tfstate             # backup
terraform force-unlock <LOCK_ID>                  # only if you're SURE the lock is stale
terraform plan -refresh-only                      # see drift only
terraform apply -replace=<address>                # force recreate (old 'taint')
```

### 9. Import and refactoring
Bringing **existing** infrastructure under Terraform — very relevant: most companies' DNS already exists.
```hcl
# Terraform >= 1.5: config-driven import (reviewed in plan, can be done in CI)
import {
  to = akamai_dns_record.www
  id = "example.com#www.example.com#CNAME"
}
```
```bash
terraform plan -generate-config-out=generated.tf   # Terraform writes the resource block for you
terraform import akamai_dns_record.www "example.com#www.example.com#CNAME"   # older CLI way
```
Rename/move without destroying:
```hcl
moved {
  from = akamai_dns_record.www
  to   = module.records.akamai_dns_record.this["www-cname"]
}
```
Terraform 1.7+ also has `removed { from = ... lifecycle { destroy = false } }` to stop managing something without deleting it.

### 10. Modules
- A module is a folder of `.tf` files. The folder you run in is the **root module**.
- Call with `module "name" { source = "./modules/dns_records" ... }`. Sources: local path, Git (`git::https://...?ref=v1.2.0`), Terraform Registry, S3…
- Inputs = variables, outputs = outputs. Pin versions of remote modules.
- A module using a non-HashiCorp provider must declare it in its own `required_providers` (see [modules/dns_records/main.tf](./examples/akamai-edge-dns/modules/dns_records/main.tf)).

### 11. Environments
- **Separate directories/state per environment** (`envs/dev`, `envs/prod` calling the same modules) – most common and safest.
- **Workspaces** (`terraform workspace new prod`) – same code, separate state files. Fine for identical environments; risky because it's easy to apply to the wrong one.
- Terragrunt – wrapper to keep backend/env config DRY.

### 12. Testing and quality
- `terraform fmt -check`, `terraform validate`
- **tflint** (provider-aware linting), **checkov / tfsec / trivy config** (security scanning)
- **`terraform test`** (1.6+) with `.tftest.hcl` files; **mock providers** (1.7+) test logic without credentials → see [tests/dns.tftest.hcl](./examples/akamai-edge-dns/tests/dns.tftest.hcl).
- Policy as code: Sentinel (HCP Terraform), OPA/Conftest.

### 13. CI/CD for Terraform (GitOps style)
```
PR opened ─► fmt -check ─► validate ─► tflint/checkov ─► terraform test ─► plan (posted to PR)
                                                                              │ review + approve
merge to main ─► terraform apply <saved plan> (with lock, prod credentials from a vault) ─► smoke test (dig)
```
Tools: GitHub Actions, GitLab CI, Jenkins, Concourse (you've used `ci/pipeline.yaml`), Atlantis, HCP Terraform.
Rules: no manual changes in the UI (causes drift), least-privilege API credentials, secrets from Vault/secret store, scheduled `plan -refresh-only` to detect drift.

### 14. Provisioners (know why to avoid)
`local-exec`, `remote-exec`, `file` are a **last resort** – not tracked in state, not idempotent. Prefer cloud-init/user_data, Ansible, or images built with Packer. `terraform_data` (replaces `null_resource`) can run them on triggers.

---

## Part B — Akamai Edge DNS

### 15. Akamai DNS products (know the names)
| Product | What it is |
|--|--|
| **Edge DNS** (formerly *Fast DNS*) | Authoritative DNS hosted on Akamai's global **anycast** network. 100% uptime SLA, DDoS-resilient. |
| **Global Traffic Management (GTM)** | DNS-based load balancing: returns different answers based on data centre health, load, geography, performance. Domains end in `.akadns.net`. |
| **Shield NS53** | Protects your *own* on-prem DNS servers (DNS firewall/proxy). |
| **SIA / Secure Internet Access** | Recursive DNS with threat protection for enterprises. |
| **Akamai CDN (Ion, DSA, Download Delivery)** | Uses DNS (CNAME to `edgesuite.net` / `edgekey.net`) to route users to the nearest edge server. |

### 16. How a request reaches Akamai's edge (DNS chain)
```
user ─► resolver: www.example.com?
          │  example.com is hosted on Edge DNS (NS a1-1.akam.net ...)
          ▼
   www.example.com            CNAME  www.example.com.edgekey.net.        (customer zone, Edge DNS)
   www.example.com.edgekey.net CNAME e1234.a.akamaiedge.net.            (Akamai edge hostname)
   e1234.a.akamaiedge.net      A      23.x.x.x  ← nearest/best edge server chosen by Akamai mapping
```
- `edgesuite.net` → standard (non-secure/shared cert) delivery, maps to `akamai.net`.
- `edgekey.net` → **Enhanced TLS** (your certificate), maps to `akamaiedge.net`.
- Try it: `dig www.akamai.com +noall +answer`. Real output captured while writing this guide (IPs and TTLs vary by location and time; the `akamaiedge.net` hop isn't always visible):
  ```
  www.akamai.com.              1991  IN CNAME www.akamai.com.edgekey.net.
  www.akamai.com.edgekey.net.  20    IN A     23.212.254.81
  www.akamai.com.edgekey.net.  20    IN A     23.212.254.9
  ```
  Note the **20-second TTL** on the edge answer: Akamai keeps it short so it can re-map users quickly to a different edge server (load, failures, attacks).
- `akamai.com` itself is served by Akamai name servers (`a9-66.akam.net`, …).
- Apex problem: you **can't put a CNAME at `example.com`** (it must coexist with SOA/NS). Akamai solves this with the **`AKAMAICDN`** record type (Edge DNS-specific, like ALIAS/CNAME flattening): `target = ["example.com.edgekey.net"]` — **no trailing dot**.

### 17. Authentication: EdgeGrid
Akamai APIs use **EdgeGrid** – each request is signed with HMAC-SHA256 using four values from an **API client** created in Akamai Control Center:
```ini
# ~/.edgerc   (chmod 600, never commit)
[default]
client_secret = ...
host          = akab-xxxxxxxx.luna.akamaiapis.net
access_token  = akab-...
client_token  = akab-...
```
- The API client must have the right **API service access** (e.g. *DNS — Zone Record Management: READ-WRITE*) and **group** access.
- The signature contains a timestamp, so **clock skew** on your machine causes auth errors → keep NTP in sync.
- Other tools using the same file: **Akamai CLI** (`akamai dns ...`, `akamai terraform export-zone`), `httpie-edgegrid`, the Python `edgegrid-python` library.

### 18. Provider configuration
```hcl
provider "akamai" {
  edgerc         = "~/.edgerc"
  config_section = "default"
}
# or inline (e.g. CI) – values from variables marked sensitive:
provider "akamai" {
  config {
    host          = var.akamai_host
    client_secret = var.akamai_client_secret
    access_token  = var.akamai_access_token
    client_token  = var.akamai_client_token
  }
}
```
Other provider options: `request_limit`, `retry_max`, `retry_wait_min/max` (useful against API rate limits).

### 19. Resources and data sources for DNS (provider v12)
| Type | Name | Purpose |
|--|--|--|
| resource | `akamai_dns_zone` | Create a zone: `contract` (req), `zone` (req), `type` (req: `primary`/`secondary`/`alias`), `group`, `comment`, `masters` (secondary), `target` (alias), `sign_and_serve` (DNSSEC), `tsig_key`, `outbound_zone_transfer`. |
| resource | `akamai_dns_record` | One **record set** (name + type, can hold several targets): `zone`, `name` (**FQDN**), `recordtype`, `ttl`, `target` (list) + type-specific fields (`priority`, `weight`, `port`…). |
| data | `akamai_contract` | Contract ID from group name. |
| data | `akamai_group` | Group ID from group name + contract. |
| data | `akamai_authorities_set` | Akamai name servers to configure at the registrar. |
| data | `akamai_dns_record_set` | Read an existing record set's `rdata`. |
| data | `akamai_zone_dnssec_status` | DNSSEC status of zones. |
| resources | `akamai_gtm_domain`, `akamai_gtm_datacenter`, `akamai_gtm_property`, `akamai_gtm_geomap`, `akamai_gtm_cidrmap`, `akamai_gtm_asmap`, `akamai_gtm_resource` | GTM load balancing. |

Zone types:
- **primary** – Akamai is the master; you edit records there. SOA and NS records are created automatically.
- **secondary** – your own master (e.g. BIND) is the source of truth; Akamai pulls it via **AXFR/IXFR**, ideally signed with **TSIG**. Set `masters = ["203.0.113.5"]`.
- **alias** – a zone that reuses another zone's records (`target = "example.com"`), e.g. many vanity domains with the same content.

### 20. Record examples (exact provider format)
```hcl
# A record set with two IPs (round robin)
resource "akamai_dns_record" "apex_a" {
  zone       = "example.com"
  name       = "example.com"                 # apex = zone name
  recordtype = "A"
  ttl        = 300
  target     = ["192.0.2.10", "192.0.2.11"]
}

# CNAME to the Akamai edge hostname
resource "akamai_dns_record" "www" {
  zone       = "example.com"
  name       = "www.example.com"
  recordtype = "CNAME"
  ttl        = 300
  target     = ["www.example.com.edgekey.net."]
}

# MX – "preference host."
resource "akamai_dns_record" "mx" {
  zone       = "example.com"
  name       = "example.com"
  recordtype = "MX"
  ttl        = 3600
  target     = ["10 mx1.example.com.", "20 mx2.example.com."]
}

# TXT – the quotes are part of the value
resource "akamai_dns_record" "spf" {
  zone       = "example.com"
  name       = "example.com"
  recordtype = "TXT"
  ttl        = 3600
  target     = ["\"v=spf1 include:_spf.example.net -all\""]
}

# CAA – which CAs may issue certificates
resource "akamai_dns_record" "caa" {
  zone       = "example.com"
  name       = "example.com"
  recordtype = "CAA"
  ttl        = 3600
  target     = ["0 issue \"letsencrypt.org\""]
}

# SRV – priority/weight/port as fields
resource "akamai_dns_record" "sip" {
  zone       = "example.com"
  name       = "_sip._tcp.example.com"
  recordtype = "SRV"
  ttl        = 300
  priority   = 10
  weight     = 60
  port       = 5060
  target     = ["sip1.example.com."]
}

# Apex to CDN (Edge DNS only) – NO trailing dot
resource "akamai_dns_record" "apex_cdn" {
  zone       = "example.com"
  name       = "example.com"
  recordtype = "AKAMAICDN"
  ttl        = 300
  target     = ["example.com.edgekey.net"]
}
```
Remember:
1. `name` is the **FQDN**.
2. One resource = one **record set** (name + type). Two A records for the same name go in **one** resource's `target` list, not two resources (two resources would fight over the same record set).
3. A name with a CNAME **can't have any other record type**.

### 21. Getting existing Akamai DNS into Terraform
- **Akamai CLI Terraform package** (`akamai install terraform`), the fastest way to adopt an existing zone:
  ```bash
  akamai terraform export-zone --resources example.com                    # JSON list of record sets
  akamai terraform export-zone --createconfig --importscript example.com  # .tf files + import script
  ```
  Useful flags: `--recordname` (only some records), `--segmentconfig` (modular output), `--tfworkpath` (output dir). ALIAS zones can't be exported.
- Or write `import {}` blocks with IDs `example.com` (zone) and `example.com#www.example.com#CNAME` (record), then `terraform plan -generate-config-out=generated.tf`.
- After import, `terraform plan` must show **no changes** before you trust it.

### 22. DNS operational knowledge for Terraform changes
- **TTL strategy for migrations**: lower the TTL (e.g. 3600 → 60) **at least one old-TTL period before** the change, make the change, verify, then raise it again.
- **Changes are not instant to users**: Akamai's authoritative servers update quickly, but resolvers cache answers for the old TTL. Negative answers (NXDOMAIN) are cached for the SOA minimum/negative TTL.
- **Verify on the authoritative server first**: `dig @a1-1.akam.net www.example.com +norecurse`. Then check public resolvers: `dig @8.8.8.8`, `dig @1.1.1.1`.
- **Delegation**: the registrar's NS records for the domain must point to the Akamai name servers (`akamai_authorities_set`), otherwise nobody asks Akamai.
- **DNSSEC** (`sign_and_serve = true`): Akamai signs the zone; you must publish the **DS** record at the registrar/parent. A wrong or stale DS → validating resolvers return **SERVFAIL** for the whole domain.
- **Blast radius**: DNS mistakes take down websites, email, certificate renewals. Use small PRs, plan review, `prevent_destroy` on zones, and staged rollouts (test subdomain first).

### 23. GTM in one minute
GTM is DNS-based load balancing between data centres/clouds:
- **Domain** (`example.akadns.net`) → **Datacenters** → **Properties** (e.g. `www`) with **traffic targets** (servers per datacenter) and **liveness tests** (HTTP/HTTPS/TCP checks).
- Common property types: `failover`, `weighted-round-robin`, `performance`, `geographic`, `cidrmapping`, `asmapping` (plus a few more variants such as `weighted-hashed` and `qtr`).
- GTM domain types (`akamai_gtm_domain.type`): `basic`, `full`, `weighted`, `static`, `failover-only`.
- Your zone points to it: `www.example.com CNAME www.example.akadns.net.`
- If the primary data centre fails its liveness test, GTM hands out the backup's IPs. The failover speed depends on the **TTL** (GTM uses short TTLs, e.g. 30–60s).

---

## Part C — How it all fits (what to say in the interview)

> "I manage DNS as code: zones and records live in Git as Terraform using the Akamai provider, with a module that takes a map of records and uses `for_each`, so each record has a stable key. State is remote with locking. Every PR runs fmt, validate, tflint and `terraform test` with a mocked provider, and posts the plan for review. Merge applies the saved plan using an EdgeGrid API client with least privilege, kept in a vault. Existing zones are adopted with the Akamai CLI `export-zone` or `import` blocks, and I make sure the first plan shows no changes. For risky changes I lower TTLs first, verify against the authoritative server with `dig +norecurse`, then against public resolvers, and I have a rollback ready: revert the commit and apply again."

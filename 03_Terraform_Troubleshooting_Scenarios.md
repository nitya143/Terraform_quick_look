# Terraform + Akamai DNS — Troubleshooting Scenarios

Each scenario: **Break it** (reproducible with Terraform alone, no Akamai account, unless marked *verbal*) → **Symptoms** → collapsible **Diagnose & fix** → **Say:**.
All error messages marked *(verified)* were captured from Terraform 1.17 / akamai provider 12.0 while writing this.

---

## Troubleshooting framework

```
1. Read the error fully: which resource address? which phase (init / validate / plan / apply)?
2. Phase tells you the layer:
     init      → providers, modules, backend, versions
     validate  → syntax, types, references
     plan      → variables, expressions, data sources, provider auth, refresh/drift
     apply     → provider API errors (permissions, conflicts, rate limits, invalid values)
3. Re-run with more detail:  TF_LOG=DEBUG terraform plan 2> debug.log   (TF_LOG_PROVIDER=DEBUG for provider only)
4. Inspect state:  terraform state list / state show <addr> / plan -refresh-only
5. Isolate:  terraform console, -target=<addr> (only for debugging), smaller config
6. For DNS: verify the result outside Terraform with dig (authoritative first, then public resolvers)
```

| Symptom | First thing to check |
|--|--|
| `init` fails on provider | `required_providers` source/version (in **every module**), network/proxy, `.terraform.lock.hcl` |
| `Error acquiring the state lock` | Is another run active? CI job crashed? then `force-unlock` |
| Plan wants to destroy/recreate unexpectedly | Renamed resource (→ `moved`), `count` index shift, attribute that "forces replacement", wrong workspace/state |
| Plan shows changes nobody made | Drift (manual change in UI) → `plan -refresh-only` |
| 401/403/400 from Akamai | `.edgerc` section/host, API client permissions, group access, clock skew |
| Applied fine but DNS answer is old | TTL/resolver cache, not delegated to Akamai, querying wrong server |
| SERVFAIL after enabling DNSSEC | DS record at registrar doesn't match |

---

## Scenario 1 — Module can't find the Akamai provider *(verified)*
**Break it**
```bash
mkdir -p s1/modules/m && cd s1
cat > modules/m/main.tf <<'EOF'
resource "akamai_dns_record" "r" {
  zone       = "a.com"
  name       = "a.com"
  recordtype = "A"
  ttl        = 300
  target     = ["192.0.2.1"]
}
EOF
echo 'module "m" { source = "./modules/m" }' > main.tf
terraform init
```
<details><summary>Diagnose & fix</summary>

```
- Finding latest version of hashicorp/akamai...
Error: Failed to query available provider packages
hashicorp/akamai: provider registry registry.terraform.io does not have a provider named registry.terraform.io/hashicorp/akamai
```
When a module doesn't declare `required_providers`, Terraform assumes the `hashicorp/` namespace. Fix: in the module add
```hcl
terraform {
  required_providers {
    akamai = { source = "akamai/akamai" }
  }
}
```
**Say:** "Third-party providers must be declared with their source in every module that uses them, otherwise Terraform looks for hashicorp/<name>."
</details>

---

## Scenario 2 — Provider version constraint can't be met *(verified)*
**Break it**
```hcl
terraform {
  required_providers {
    akamai = { source = "akamai/akamai", version = "~> 99.0" }
  }
}
```
<details><summary>Diagnose & fix</summary>

`Error: Failed to query available provider packages ... no available releases match the given constraints ~> 99.0`.
Also common: the lock file pins an older version than the new constraint allows → `terraform init -upgrade`. Two modules with incompatible constraints → align them. Commit `.terraform.lock.hcl` so CI and laptops use the same build.
</details>

---

## Scenario 3 — Wrong Terraform version *(verified)*
**Break it**
```hcl
terraform { required_version = "< 1.0" }
```
<details><summary>Diagnose & fix</summary>

`Error: Unsupported Terraform Core version`. Install the right version (use **tfenv** or **tfswitch** to manage several versions), or update the constraint if the code really supports newer versions.
</details>

---

## Scenario 4 — EdgeGrid credentials: missing / invalid *(verified)*
**Break it** (inside [examples/akamai-edge-dns](./examples/akamai-edge-dns/))
```bash
cp terraform.tfvars.example terraform.tfvars
terraform init
terraform plan -var edgerc_path=./missing.edgerc
printf '[default]\nclient_secret = abc\nhost = akab-fake.luna.akamaiapis.net\naccess_token = akab-fake\nclient_token = akab-fake\n' > fake.edgerc
terraform plan -var edgerc_path=./fake.edgerc
```
<details><summary>Diagnose & fix</summary>

Missing file:
```
Error: error reading Akamai EdgeGrid configuration: loading config file: open ./missing.edgerc: no such file or directory
  with provider["registry.terraform.io/akamai/akamai"]
```
Invalid credentials:
```
"title": "Bad request",
"detail": "The host header is not valid service consumer token",
"statusCode": 400
  with data.akamai_contract.this
```
Checklist for Akamai auth problems:
1. Right file and **section** (`config_section`), with all 4 keys and no extra quotes or spaces.
2. `host` matches the credential's API client (no `https://`).
3. **401 / invalid signature / timestamp errors** → check the system clock (`timedatectl`, NTP). EdgeGrid signs with a timestamp.
4. **403 Forbidden** → the API client lacks the API service (e.g. *DNS — Zone Record Management* READ-WRITE) or isn't allowed on that group/contract.
5. Multiple accounts → account switch key.
**Say:** "The first API call is usually a data source like akamai_contract, so auth errors appear there. I check the edgerc section, the API client's permissions, and the clock."
</details>

---

## Scenario 5 — Renamed resource wants to destroy and recreate *(verified)*
**Break it**
```hcl
resource "local_file" "hello" {
  filename = "${path.module}/hello.txt"
  content  = "hi\n"
}
```
`terraform apply`, then rename `hello` → `greeting` in the code and run `terraform plan`.
<details><summary>Diagnose & fix</summary>

Plan: `1 to add, 1 to destroy`. Terraform sees a new address. For a DNS record that means **delete then re-create = outage**.
Fix:
```hcl
moved {
  from = local_file.hello
  to   = local_file.greeting
}
```
Same when moving resources into a module: `from = akamai_dns_record.www`, `to = module.records.akamai_dns_record.this["www-cname"]`.
**Say:** "Refactoring must never change real infrastructure. I use moved blocks and require the plan to show 0 to add and 0 to destroy."
</details>

---

## Scenario 6 — `count` index shift deletes the wrong records *(verified)*
**Break it**
```hcl
variable "names" { default = ["alpha", "bravo", "charlie"] }
resource "local_file" "f" {
  count    = length(var.names)
  filename = "${path.module}/${var.names[count.index]}.txt"
  content  = var.names[count.index]
}
```
Apply, then remove `"bravo"` from the list and plan.
<details><summary>Diagnose & fix</summary>

```
# local_file.f[1] must be replaced
# local_file.f[2] will be destroyed  (because index [2] is out of range for count)
Plan: 1 to add, 0 to change, 2 to destroy.
```
With `for_each = toset(var.names)` the same change gives `local_file.f["bravo"] will be destroyed — Plan: 0 to add, 0 to change, 1 to destroy`. Migrate existing `count` resources with `moved { from = local_file.f[0] to = local_file.f["alpha"] }` blocks.
</details>

---

## Scenario 7 — Drift: someone changed DNS in the Akamai UI *(simulated)*
**Break it**
```bash
terraform apply -auto-approve        # with a local_file resource
echo "manual edit" > hello.txt       # change outside Terraform
terraform plan
```
<details><summary>Diagnose & fix</summary>

Plan wants to put back the coded value (here a replace, for a DNS record usually an in-place update `~ target`). Steps:
1. `terraform plan -refresh-only` → shows exactly what changed outside.
2. Decide: was the manual change **correct** (an emergency fix)? Then **update the code** to match. Otherwise apply to revert it.
3. Prevent it: read-only UI access for most users, scheduled drift-detection pipeline (`plan -detailed-exitcode` returns **2** when there are changes), alerts.
**Say:** "Terraform will silently revert a hotfix made in the UI on the next apply, so drift has to be reconciled into code first."
</details>

---

## Scenario 8 — Record already exists in Akamai (not in state) — *verbal, from provider source*
**Situation:** `www.example.com CNAME` was created by hand. A new Terraform config also defines it and you run apply.
<details><summary>Diagnose & fix</summary>

The akamai provider's record **create** checks whether the record set exists. If it does, it **updates it to your values and takes ownership**, with no error. So:
- The manual value is silently overwritten (could be an outage if your value is wrong).
- If **two** Terraform configs (or a module and a standalone resource) manage the same name+type, every apply flips it back and forth (endless diff).
Fix and prevent: adopt existing records with `import` blocks / `akamai terraform export-zone` and confirm "no changes" before the first apply. Keep **one owner** per zone (one state). Use `terraform state list` across repos to look for duplicates.
</details>

---

## Scenario 9 — Two resources for the same record set — *verbal*
**Situation:** someone writes two `akamai_dns_record` resources for `api.example.com` type `A` (one per IP).
<details><summary>Diagnose & fix</summary>

A record set = name + type. Both resources write the **whole** set, so the last one applied wins and the next plan shows a diff on the other. Fix: one resource with `target = ["192.0.2.1", "192.0.2.2"]`.
</details>

---

## Scenario 10 — CNAME at apex / CNAME next to other records
**Break it** (local-practice or module validation)
```bash
cd examples/local-practice
terraform plan -var 'records={bad={name="@",type="CNAME",targets=["x.example.lab."]}}'
```
<details><summary>Diagnose & fix</summary>

Our validation stops it: `Error: Invalid value for variable — A CNAME is not allowed at the zone apex.` *(verified)*. Without validation the Akamai API rejects it at **apply** time (later and messier). DNS rule (RFC 1034): a CNAME can't coexist with other data at the same name, and the apex always has SOA+NS. For the apex to the CDN use **`AKAMAICDN`** (Edge DNS) or A/AAAA records. Same for `www` having both CNAME and TXT → move the TXT or use A records.
**Say:** "I put DNS rules into variable validation so mistakes fail at plan time, not in production."
</details>

---

## Scenario 11 — Trailing dot / quoting mistakes — *verbal (provider behaviour)*
<details><summary>Diagnose & fix</summary>

| Mistake | Result |
|--|--|
| `name = "www"` instead of `"www.example.com"` | Wrong name, or API error because the name isn't in the zone. `name` is the FQDN. |
| TXT target without inner quotes, e.g. `["v=spf1 -all"]` | Value is split on spaces into several strings. Use `["\"v=spf1 -all\""]`. |
| TXT longer than 255 characters | DNS splits it into several quoted strings of max 255 characters each. Older provider versions rejected long TXT targets with an unclear error (fixed in akamai provider 11.1.0), so stay on a current version. |
| `AKAMAICDN` target with trailing dot | Provider rejects: `target for AKAMAICDN record must not contain a trailing dot`. |
| CNAME / MX target without trailing dot in a BIND zone file | Becomes relative: `web` → `web.example.lab.example.lab.` (classic zone-file bug). |
</details>

---

## Scenario 12 — State lock stuck
**Break it**
Terminal 1: `terraform apply` (leave it at the "Enter a value" prompt). Terminal 2: `terraform plan`.
<details><summary>Diagnose & fix</summary>

```
Error: Error acquiring the state lock
Lock Info:
  ID:        6f1c...
  Operation: OperationTypeApply
  Who:       root@controlplane
```
1. Find who holds it (Who/Created). Is the run still active (CI job, a colleague)?
2. Wait, or use `-lock-timeout=5m` in CI.
3. Only if the process is definitely dead: `terraform force-unlock 6f1c...`.
**Never** use `-lock=false` against shared state.
</details>

---

## Scenario 13 — `for_each` with values unknown until apply *(verified)*
**Break it**
```hcl
resource "random_pet" "p" {}
resource "terraform_data" "x" {
  for_each = toset([random_pet.p.id])
}
```
<details><summary>Diagnose & fix</summary>

`Error: Invalid for_each argument ... When working with unknown values in for_each, it's better to use a map value where the keys are defined statically ... Alternatively, you could use the -target planning option to first apply only the resources that the for_each value depends on`.
Fix: keys must come from **known values** (variables, static strings). Use a map with static keys and put the unknown values in the map **values**.
</details>

---

## Scenario 14 — Duplicate keys in a for expression *(verified)*
**Break it**
```hcl
locals {
  recs = [{ name = "www", type = "A" }, { name = "www", type = "A" }]
  m    = { for r in local.recs : "${r.name}-${r.type}" => r }
}
output "m" { value = local.m }
```
<details><summary>Diagnose & fix</summary>

`Error: Duplicate object key ... If duplicates are expected, use the ellipsis (...) after the value expression to enable grouping by key.`
Here it's a real bug: the same record defined twice. Remove the duplicate, or group with `=> r...` when grouping is intended.
</details>

---

## Scenario 15 — Dependency cycle *(verified)*
**Break it**
```hcl
resource "terraform_data" "a" { input = terraform_data.b.output }
resource "terraform_data" "b" { input = terraform_data.a.output }
```
<details><summary>Diagnose & fix</summary>

`Error: Cycle: terraform_data.a, terraform_data.b` (Terraform lists the resources on separate lines). Break it by removing one reference, splitting into two stages, or computing the shared value in a variable/local. `terraform graph | dot -Tpng > g.png` helps visualise it.
</details>

---

## Scenario 16 — Lost or corrupted state
**Break it**
```bash
cp terraform.tfstate /tmp/backup.tfstate
rm terraform.tfstate
terraform plan        # wants to create everything again
```
<details><summary>Diagnose & fix</summary>

Without state Terraform thinks nothing exists. Applying now would try to create duplicates. For Akamai DNS it would overwrite records and take them over (see Scenario 8), and **zone create would fail** because the zone exists.
Recover: restore a backup or the previous **version** of the remote state object (S3 versioning). Otherwise re-import everything (`import` blocks / Akamai CLI export).
Prevent: remote backend + versioning + locking + restricted access, `terraform state pull` backups before risky operations.
</details>

---

## Scenario 17 — Applied successfully but users still get the old IP — *verbal*
<details><summary>Diagnose & fix</summary>

1. Check Akamai's authoritative answer: `dig @a1-1.akam.net www.example.com +norecurse` (use your zone's name servers from `dig NS example.com`). Correct here? Then Terraform/Akamai did their job.
2. Public resolvers: `dig @8.8.8.8 www.example.com`, `dig @1.1.1.1 ...` — look at the **remaining TTL** in the answer. Old data stays until it expires.
3. Was the old TTL long (e.g. 86400)? Users may wait up to a day. That's why you **lower TTL in advance**.
4. Negative caching: if the name didn't exist before, NXDOMAIN is cached for the SOA negative TTL.
5. Is the domain even delegated to Akamai? `dig NS example.com +trace`. If the registrar still points to the old provider, your changes are invisible.
6. Browser/OS caches: `resolvectl flush-caches`, `ipconfig /flushdns`, browser DNS cache.
</details>

---

## Scenario 18 — SERVFAIL after enabling DNSSEC — *verbal*
<details><summary>Diagnose & fix</summary>

`sign_and_serve = true` makes Akamai sign the zone, but the **parent** (registrar/TLD) must have a **DS** record matching the zone's KSK.
- `dig example.com +dnssec` → SERVFAIL from validating resolvers (8.8.8.8, 1.1.1.1), but `+cd` (checking disabled) works → DNSSEC chain broken.
- Compare `dig DS example.com @<tld-server>` with the DNSKEY published by Akamai (`dig DNSKEY example.com @a1-1.akam.net`). Tools: DNSViz, Verisign DNSSEC Debugger.
- Fix the DS at the registrar. When **moving away** from a DNSSEC provider, remove the DS **first** and wait for its TTL.
</details>

---

## Scenario 19 — Rate limiting / slow applies on big zones — *verbal*
<details><summary>Diagnose & fix</summary>

Hundreds of records → many API calls → HTTP 429 or long applies. Options: provider settings `request_limit`, `retry_max`, `retry_wait_min/max`; lower `-parallelism`; split very large zones into several states by subdomain/team; for bulk migrations use zone file import via the Edge DNS API/UI, then `terraform import`.
</details>

---

## Scenario 20 — Secret leaked through state or logs — *verbal*
<details><summary>Diagnose & fix</summary>

TSIG secrets, GTM liveness credentials and passwords end up in **state in plain text**, even when marked `sensitive`. `TF_LOG=DEBUG` output can contain request bodies.
Fix: rotate the secret; restrict and encrypt the backend; never commit state or `.edgerc`; add `.gitignore` entries (`*.tfstate*`, `.terraform/`, `*.tfvars` with secrets, `.edgerc`); use secret scanners in CI; pass secrets via environment/vault.
</details>

---

## Verbal-only scenarios (Akamai flavour)

**Q: A teammate's PR plan shows `-/+` (replace) on the `www` record. Approve?**
No — first understand why. Usually a renamed resource address (needs `moved`), a `count` shift, or a key change in the `for_each` map. A replace on DNS = delete + create = brief NXDOMAIN, which then gets negative-cached. The plan for a pure value change should be `~` update in place.

**Q: You need to move 300 domains from another DNS provider to Akamai Edge DNS with Terraform.**
Export the zones (AXFR or the provider's export) → create them on Akamai (as **secondary** first if you want a safe sync period, or primary with records generated from the export) → generate Terraform (Akamai CLI `export-zone`) → verify every record by comparing `dig` answers from the old vs Akamai name servers with a script → lower TTLs on NS at the registrar → switch delegation in batches → monitor → raise TTLs. DNSSEC: remove the old DS before switching, re-sign on Akamai, add the new DS.

**Q: How do you stop someone destroying a production zone with Terraform?**
`prevent_destroy` on zones, plan review in PRs (block merges if the plan contains `delete` on zones/records unless labelled), policy as code (OPA/Sentinel), least-privilege API clients (CI can't delete zones), separate state for prod, and versioned state.

**Q: Plan works on your laptop but fails in CI.**
Different Terraform/provider versions (lock file not committed, `required_version`), missing credentials/section in CI, different working directory or backend config, network/proxy to the Akamai API, clock skew on the runner (EdgeGrid).

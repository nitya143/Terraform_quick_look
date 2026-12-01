# Terraform + Akamai DNS — Interview Q&A

Pattern: **what it is → how it works → example → gotcha**.

---

## A. Terraform core

**1. What is Terraform and why use IaC?**
A declarative IaC tool. You describe the desired infrastructure in HCL and Terraform calls provider APIs to create, update or delete resources to match. Benefits: version control and review (PRs), repeatability across environments, audit trail, faster recovery, fewer manual mistakes, drift detection.

**2. Declarative vs imperative?**
Declarative = describe the end state (Terraform, Kubernetes YAML). Imperative = list the steps (bash scripts, many Ansible playbooks). With declarative tools you don't handle "already exists" logic. The tool computes the diff.

**3. Explain init / plan / apply / destroy.**
`init` downloads providers and modules and configures the backend. `plan` refreshes state, compares code with state and reality, and shows the diff. `apply` executes it and updates state. `destroy` deletes everything in state.

**4. What is the state file and why is it needed?**
JSON mapping resource addresses to real IDs and attributes. Needed to know what Terraform owns, compute diffs, track dependencies, and for performance. It can hold secrets, so store it remotely, encrypted, locked and versioned. Never put it in Git.

**5. Remote backend and locking?**
A backend stores state remotely (S3, GCS, Azure Blob, HCP Terraform, Consul, Postgres). Locking stops two concurrent applies from corrupting state: S3 lockfile or DynamoDB, native in others.

**6. What is drift and how do you handle it?**
Drift = reality differs from state/code because of manual changes. Detect with `plan -refresh-only` or scheduled `plan -detailed-exitcode` (exit 2 = changes). Fix by putting the change into code, or by applying to revert it. Prevent with restricted UI access.

**7. Provider vs resource vs data source vs module?**
Provider = plugin for an API (akamai, aws). Resource = object Terraform manages. Data source = read-only lookup of something that already exists (`akamai_contract`). Module = reusable group of resources with inputs and outputs.

**8. count vs for_each?**
`count` = indexed copies; removing a middle element shifts indexes, which causes replace/destroy of later items. `for_each` = keyed by map keys or set values; stable identity. Use `for_each` for things like DNS records, users, buckets. `count` is fine for on/off (`count = var.enabled ? 1 : 0`).

**9. How do you manage multiple environments?**
Preferred: separate root directories or state per env calling shared versioned modules, with separate credentials and backends. Workspaces are OK for identical, low-risk envs. Terragrunt helps keep config DRY.

**10. Variable precedence?**
default < `TF_VAR_x` env < `terraform.tfvars` < `*.auto.tfvars` < `-var` / `-var-file` (last wins).

**11. `sensitive = true` — does it protect secrets?**
It only hides values in CLI output and plan. Values are still **plain text in state**. Protect state, and pull secrets from Vault or a secret manager at runtime.

**12. How do you import existing infrastructure?**
Terraform ≥ 1.5: `import { to = ..., id = ... }` blocks plus `terraform plan -generate-config-out=gen.tf`, reviewed via PR. Old way: `terraform import ADDR ID`. For Akamai: `akamai terraform export-zone`. After import the plan must show **no changes**.

**13. `moved` block / `terraform state mv`?**
Rename or move resources (including into modules) without destroying them. `moved` is declarative and reviewable; `state mv` is a manual CLI change.

**14. `terraform state rm` vs `destroy`?**
`state rm` makes Terraform forget a resource; the real object stays. `destroy` deletes the real object. Newer: the `removed` block with `destroy = false`.

**15. What does `-target` do and should you use it?**
Plans or applies only specific resources and their dependencies. Only for exceptional recovery or debugging. Regular use leaves state and code inconsistent.

**16. What do the lifecycle arguments do?**
`prevent_destroy` (block deletion), `create_before_destroy` (zero-downtime replacement), `ignore_changes` (accept outside changes for some attributes), `replace_triggered_by`, plus `precondition` / `postcondition`.

**17. Implicit vs explicit dependency?**
Implicit = attribute reference (the preferred way). Explicit = `depends_on` when there's a hidden dependency. Terraform builds a DAG and runs independent nodes in parallel.

**18. What is the `.terraform.lock.hcl` file?**
Records the exact provider versions and checksums chosen by `init`. Commit it for reproducible runs. Update with `terraform init -upgrade`.

**19. How do you test Terraform?**
`fmt -check`, `validate`, tflint, security scanners (checkov/tfsec/trivy), `terraform test` with `.tftest.hcl` (1.6+) and **mock providers** (1.7+) for unit-style tests without credentials, plan review, and post-apply smoke tests (e.g. `dig`). Terratest (Go) for full integration tests.

**20. Provisioners — when?**
Last resort; they're not tracked in state. Prefer cloud-init, configuration management (Ansible) or baked images.

**21. Terraform vs Ansible?**
Terraform provisions infrastructure declaratively, with state. Ansible configures systems procedurally over SSH, without state. Use them together: Terraform creates, Ansible configures.

**22. Terraform vs OpenTofu?**
OpenTofu is the Linux Foundation fork created after HashiCorp's 2023 licence change to BSL. It's mostly compatible, adds features like state encryption, and uses the `tofu` CLI.

**23. How does Terraform handle a partially failed apply?**
Resources that succeeded are saved in state; failed ones aren't (or are marked tainted if created but failing later). Fix the cause and run apply again. Terraform continues from where it got to. That's why idempotent declarative resources matter.

**24. What is a "forces replacement" attribute?**
An attribute the API can't change in place, so Terraform must destroy and create. The plan shows `-/+` and `# forces replacement`. Use `create_before_destroy` when possible, and always read the plan for these.

**25. CI/CD pipeline for Terraform?**
PR: fmt → validate → lint/security → test → `plan -out` → post the plan to the PR → review. Merge: apply the saved plan with a locked backend and least-privilege credentials from a vault → smoke test → notify. Scheduled drift detection.

---

## B. Akamai Edge DNS + Terraform

**26. What is Akamai Edge DNS?**
Akamai's authoritative DNS service (formerly Fast DNS), served from a global anycast network with a 100% availability SLA and built-in DDoS absorption. It supports primary, secondary and alias zones, DNSSEC (sign and serve), zone apex mapping to the CDN (`AKAMAICDN`), and API/Terraform/CLI management.

**27. How does the Akamai Terraform provider authenticate?**
EdgeGrid: an API client from Akamai Control Center gives `client_token`, `client_secret`, `access_token` and `host`, stored in `~/.edgerc` sections or a provider `config {}` block. Requests are HMAC-SHA256 signed with a timestamp, so clock skew breaks auth.

**28. Which resources manage DNS?**
`akamai_dns_zone` (contract, zone, type primary/secondary/alias, group, DNSSEC, TSIG) and `akamai_dns_record` (zone, `name` = FQDN, `recordtype`, `ttl`, `target` list + type-specific fields). Data sources: `akamai_contract`, `akamai_group`, `akamai_authorities_set`, `akamai_dns_record_set`.

**29. Primary vs secondary vs alias zone?**
Primary: Akamai holds the master copy and you edit it via API/Terraform. Secondary: Akamai transfers the zone (AXFR/IXFR, TSIG-signed) from your master. Alias: reuses another zone's records for many identical domains.

**30. What is the AKAMAICDN record?**
An Edge DNS-specific record type for the zone **apex**. It points the apex at an Akamai edge hostname (like CNAME flattening / ALIAS), because a real CNAME can't be at the apex. The target has no trailing dot.

**31. How does a site get onto the Akamai CDN at the DNS level?**
Create a property and edge hostname (`www.example.com.edgekey.net` for Enhanced TLS, `.edgesuite.net` for standard TLS) → test on staging → change `www.example.com` to a CNAME pointing to the edge hostname. Akamai's mapping system then answers with the best edge server IPs using short TTLs (~20 s).

**32. How do you import an existing zone?**
`akamai terraform export-zone --resources` then `--createconfig --importscript`, or write import blocks: zone ID `example.com`, record ID `example.com#www.example.com#CNAME`. Then the plan must show no changes.

**33. What happens if Terraform creates a record that already exists in Akamai?**
The provider updates the existing record set to the configured values and takes ownership. There's no error, so manual values can be silently overwritten. Always import first, and keep one owner per zone.

**34. How would you structure DNS-as-code for many zones and teams?**
A versioned module for records (map + `for_each` + validations: no apex CNAME, TTL range, allowed types), one state per zone or group of zones, CODEOWNERS per zone directory, a PR pipeline with plan output, policy checks (no deletes without approval), and least-privilege API clients per pipeline.

**35. What's GTM and how is it configured with Terraform?**
Global Traffic Management = DNS-based load balancing with health checks. Resources: `akamai_gtm_domain` (`*.akadns.net`), `akamai_gtm_datacenter`, `akamai_gtm_property` (type such as failover / weighted-round-robin / performance / geographic, with `traffic_target` and `liveness_test` blocks), plus maps (geo/cidr/as). Your zone CNAMEs `www` to `www.example.akadns.net`.

---

## C. DNS knowledge they'll test alongside Terraform

**36. What is TTL and how do you use it in changes?**
How long resolvers may cache an answer. Before a migration, lower the TTL at least one old-TTL period ahead, make the change, verify, then raise it again.

**37. Why can't a CNAME be at the apex?**
A CNAME means "this name is an alias, no other data here", but the apex must have SOA and NS records (RFC 1034/1912). Solutions: ALIAS/ANAME/CNAME flattening, `AKAMAICDN`, or A/AAAA records.

**38. Authoritative vs recursive DNS?**
Authoritative servers (Akamai Edge DNS) hold the zone and give the final answer. Recursive resolvers (ISP, 8.8.8.8) find the answer by walking root → TLD → authoritative, and cache it.

**39. How do you check a change "at the source"?**
`dig @<akamai-ns> name type +norecurse` (authoritative, no cache). Then public resolvers to see caching.

**40. What's the SOA record and its fields?**
Primary NS, admin mailbox, serial, refresh, retry, expire, minimum (used as the negative-cache TTL). The serial must increase for secondaries to transfer changes.

**41. What is DNSSEC and what can go wrong?**
It signs records (RRSIG) with zone keys (DNSKEY), and the parent publishes a DS hash, building a chain of trust. A wrong DS or expired signatures make validating resolvers return SERVFAIL for the whole domain.

**42. What is anycast and why does Akamai use it for DNS?**
The same IP is announced via BGP from many locations; users reach the nearest one. Benefits: low latency, resilience (a site failure is just withdrawn from BGP), and spreading DDoS traffic across the network.

---

## D. Scenario questions — model answers

**S1. "Walk me through adding a new subdomain `api.example.com` pointing to a load balancer."**
"Add an entry to the records map: `api-a = { name = "api", type = "A", ttl = 300, targets = [...] }`, or a CNAME if the LB has a hostname. Open a PR. CI runs fmt/validate/tests and posts the plan, which should show exactly `1 to add`. After review, merge; the pipeline applies the saved plan. I verify with `dig @<akamai-ns> api.example.com +norecurse` and `curl`."

**S2. "Plan shows 40 records will be destroyed and re-created after someone 'cleaned up' the code."**
"Stop. That's almost certainly an address change: a rename, moving into a module, or count → for_each. Add `moved` blocks until the plan shows 0 add / 0 destroy. Never apply a refactor that touches live DNS."

**S3. "Someone fixed a record in the Akamai UI during an incident. Next Terraform run?"**
"It would revert the fix. I'd run `plan -refresh-only`, update the code to the fixed value via PR, and apply so code, state and reality agree. Then add drift detection and review UI access."

**S4. "How would you migrate the website apex `example.com` to the CDN?"**
"Since a CNAME isn't allowed at the apex, use an `AKAMAICDN` record targeting `example.com.edgekey.net` (no trailing dot). Lower the A record TTL beforehand, test the edge on staging, swap the record set in one PR (A destroy + AKAMAICDN create), verify, and keep the rollback commit ready."

**S5. "Terraform apply failed half way with a 403."**
"Some records were changed and some not; state reflects what succeeded. 403 = the API client lacks permission for that service/group (or, for some records, a contract feature). Fix the API client permissions, re-run apply, and it continues. Then check the plan shows no changes."

**S6. "Users in one region still see the old IP an hour after the change."**
"Verify the authoritative answer first. If it's correct, it's resolver caching: check remaining TTLs on resolvers in that region. If the old TTL was long, we wait. Then I'd make sure our process always lowers TTLs before changes. Also check whether some resolvers are hitting a stale secondary (SOA serial) or whether delegation isn't fully on Akamai."

**S7. "Design a safe DNS-as-code pipeline for Akamai."**
"Repo per zone group, module with validations, remote locked versioned state, PR plan with policy checks (block zone deletes, require extra approval for apex/MX/NS changes), apply only from CI using a scoped API client from Vault, post-apply `dig` checks against Akamai NS, scheduled drift detection, alerts, and a documented rollback (revert + apply)."

---

## E. Quick-fire
- Default parallelism? **10**
- Exit code for `plan -detailed-exitcode` with changes? **2** (0 = none, 1 = error)
- File that pins provider versions? **.terraform.lock.hcl**
- Where do non-HashiCorp providers need declaring? **`required_providers` in every module using them**
- Akamai record import ID? **`zone#fqdn#TYPE`**
- Akamai record `name` — short or FQDN? **FQDN**
- Edge hostname suffixes? **edgesuite.net (standard TLS) / edgekey.net (Enhanced TLS)**
- Akamai name server pattern? **`aN-NN.akam.net`**
- GTM domain suffix? **akadns.net**
- Akamai auth scheme? **EdgeGrid (HMAC-SHA256), `~/.edgerc`**
- `~> 12.0` allows? **≥ 12.0, < 13.0**
- Tool to export existing Akamai config to Terraform? **Akamai CLI `terraform` package (`export-zone`, `export-property`, `export-domain` for GTM)**

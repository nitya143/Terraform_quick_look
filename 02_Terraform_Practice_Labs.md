# Terraform Practice Labs (35 tasks)

Practice on the Killercoda **Ubuntu** playground: <https://killercoda.com/playgrounds/scenario/ubuntu> (or Killercoda's Terraform scenarios, which have Terraform pre-installed).
Labs 1–28 need **no cloud account** (they use the `local`, `random` and `terraform_data` providers/resources). Labs 29–35 use the Akamai provider with **mocks** or a real account if you have one.

### Setup
```bash
apt-get update && apt-get install -y unzip jq bind9 bind9utils dnsutils
TF_VER=1.9.8
curl -sLo /tmp/tf.zip https://releases.hashicorp.com/terraform/${TF_VER}/terraform_${TF_VER}_linux_amd64.zip
unzip -o /tmp/tf.zip -d /usr/local/bin && terraform version
alias tf=terraform
mkdir -p ~/labs && cd ~/labs
```
Tip: make a new folder for each lab (`mkdir lab1 && cd lab1`).

---

## Level 1 — Workflow basics

**Lab 1.** Create a file `hello.txt` containing `Hello Akamai` using the `local_file` resource. Run init, plan, apply. Look at the state.
<details><summary>Solution</summary>

```hcl
# main.tf
resource "local_file" "hello" {
  filename = "${path.module}/hello.txt"
  content  = "Hello Akamai\n"
}
```
```bash
terraform init          # downloads hashicorp/local
terraform plan          # + create
terraform apply -auto-approve
cat hello.txt
terraform state list
terraform state show local_file.hello
```
</details>

**Lab 2.** Change the content and run `plan`. What symbol does the plan show, and why?
<details><summary>Solution</summary>

`-/+` **replace**: `content` is a "forces replacement" attribute for `local_file`. Some attributes update in place (`~`), others require destroy and recreate. Always read the plan for `must be replaced`. With DNS that means a brief outage.
</details>

**Lab 3.** Delete `hello.txt` by hand (`rm hello.txt`), then run `terraform plan`. Explain the result.
<details><summary>Solution</summary>

Plan shows `+ create` again. The refresh step found the real object missing (**drift**), and Terraform will bring reality back to the code. Run `terraform plan -refresh-only` to see only the drift.
</details>

**Lab 4.** Save a plan to a file, inspect it as JSON, and apply exactly that plan.
<details><summary>Solution</summary>

```bash
terraform plan -out=tfplan
terraform show tfplan
terraform show -json tfplan | jq '.resource_changes[] | {address, actions: .change.actions}'
terraform apply tfplan
```
</details>

**Lab 5.** Run `terraform fmt` on a badly indented file and `terraform validate` on a file with a typo in an attribute name.
<details><summary>Solution</summary>

```bash
terraform fmt -diff
terraform validate   # Error: Unsupported argument "contnt" ... An argument named "contnt" is not expected here
```
</details>

**Lab 6.** Destroy everything, then check the state.
<details><summary>Solution</summary>

```bash
terraform plan -destroy
terraform destroy -auto-approve
terraform state list    # empty
```
</details>

---

## Level 2 — Variables, outputs, locals

**Lab 7.** Add a variable `env` (string, default `dev`) with validation allowing only `dev`, `stage`, `prod`. Use it in the file name.
<details><summary>Solution</summary>

```hcl
variable "env" {
  type    = string
  default = "dev"
  validation {
    condition     = contains(["dev", "stage", "prod"], var.env)
    error_message = "env must be dev, stage or prod."
  }
}
resource "local_file" "cfg" {
  filename = "${path.module}/${var.env}.conf"
  content  = "environment=${var.env}\n"
}
```
```bash
terraform apply -auto-approve -var env=qa    # validation error
terraform apply -auto-approve -var env=prod
```
</details>

**Lab 8.** Prove the variable precedence order: set `env` via default, `TF_VAR_env`, `terraform.tfvars`, and `-var`. Which wins?
<details><summary>Solution</summary>

```bash
echo 'env = "stage"' > terraform.tfvars
TF_VAR_env=dev terraform plan            # tfvars (stage) beats TF_VAR
TF_VAR_env=dev terraform plan -var env=prod   # -var (prod) wins
```
Order (low → high): default < `TF_VAR_` < `terraform.tfvars` < `*.auto.tfvars` < `-var`/`-var-file`.
</details>

**Lab 9.** Add outputs: the file name, and a `sensitive` output with a secret. Show both.
<details><summary>Solution</summary>

```hcl
output "file" { value = local_file.cfg.filename }
output "token" {
  value     = "s3cr3t"
  sensitive = true
}
```
```bash
terraform apply -auto-approve
terraform output              # token = <sensitive>
terraform output -raw token   # prints it
grep s3cr3t terraform.tfstate # it's in state in plain text!
```
</details>

**Lab 10.** Use `locals` to build an FQDN from `name = "www"` and `zone = "example.com"`, with `"@"` meaning the apex. Test it in `terraform console`.
<details><summary>Solution</summary>

```hcl
variable "name" { default = "www" }
variable "zone" { default = "example.com" }
locals { fqdn = var.name == "@" ? var.zone : "${var.name}.${var.zone}" }
output "fqdn" { value = local.fqdn }
```
```bash
terraform console
> local.fqdn
> upper("cname")
> [for n in ["@","www","api"] : n == "@" ? "example.com" : "${n}.example.com"]
```
</details>

**Lab 11.** Generate a random password (`random_password`) of 20 characters and write it to a file with `0600` permissions.
<details><summary>Solution</summary>

```hcl
resource "random_password" "db" {
  length  = 20
  special = true
}
resource "local_sensitive_file" "pw" {
  filename        = "${path.module}/db.pw"
  content         = random_password.db.result
  file_permission = "0600"
}
```
</details>

---

## Level 3 — count, for_each, expressions

**Lab 12.** Create 3 files with `count`. Then remove the **middle** name from the list and run plan. What happens?
<details><summary>Solution</summary>

```hcl
variable "names" { default = ["alpha", "bravo", "charlie"] }
resource "local_file" "f" {
  count    = length(var.names)
  filename = "${path.module}/${var.names[count.index]}.txt"
  content  = var.names[count.index]
}
```
Change the list to `["alpha", "charlie"]` → plan **replaces `f[1]`** (bravo → charlie) and **destroys `f[2]`**. Index shifting causes unnecessary churn. With DNS records that means deleting and re-creating live records.
</details>

**Lab 13.** Redo Lab 12 with `for_each` over a set. Remove the middle name again and compare.
<details><summary>Solution</summary>

```hcl
resource "local_file" "f" {
  for_each = toset(var.names)
  filename = "${path.module}/${each.key}.txt"
  content  = each.value
}
```
Only `local_file.f["bravo"]` is destroyed. Stable keys = safe changes.
</details>

**Lab 14.** Use a `map(object)` of DNS-like records and `for_each` to write one file per record named `<key>.rec` containing `<fqdn> <ttl> IN <TYPE> <targets>`.
<details><summary>Solution</summary>

```hcl
variable "zone" { default = "example.lab" }
variable "records" {
  type = map(object({ name = string, type = string, ttl = optional(number, 300), targets = list(string) }))
  default = {
    www = { name = "www", type = "cname", targets = ["web.example.lab."] }
    web = { name = "web", type = "A", ttl = 60, targets = ["192.0.2.20", "192.0.2.21"] }
  }
}
resource "local_file" "rec" {
  for_each = var.records
  filename = "${path.module}/${each.key}.rec"
  content  = "${each.value.name == "@" ? var.zone : "${each.value.name}.${var.zone}"} ${each.value.ttl} IN ${upper(each.value.type)} ${join(" ", each.value.targets)}\n"
}
```
</details>

**Lab 15.** Using `for` expressions, output: (a) a list of all FQDNs, (b) a map of only `A` records, (c) a flat list of every target.
<details><summary>Solution</summary>

```hcl
output "fqdns"     { value = [for k, r in var.records : "${r.name}.${var.zone}"] }
output "a_only"    { value = { for k, r in var.records : k => r if upper(r.type) == "A" } }
output "all_tgts"  { value = flatten([for r in values(var.records) : r.targets]) }
```
</details>

**Lab 16.** Make a resource optional with `count = var.enabled ? 1 : 0` and reference it safely in an output.
<details><summary>Solution</summary>

```hcl
variable "enabled" { default = false }
resource "local_file" "opt" {
  count    = var.enabled ? 1 : 0
  filename = "${path.module}/optional.txt"
  content  = "on"
}
output "opt_file" { value = one(local_file.opt[*].filename) }   # null when disabled
```
</details>

**Lab 17.** Use a `dynamic` block. (Hint: `terraform_data` has no nested blocks, so read this pattern and explain it.)
<details><summary>Solution</summary>

```hcl
# Pattern used for akamai_dns_zone's optional tsig_key block:
dynamic "tsig_key" {
  for_each = var.tsig == null ? [] : [var.tsig]
  content {
    name      = tsig_key.value.name
    algorithm = tsig_key.value.algorithm
    secret    = tsig_key.value.secret
  }
}
```
`for_each` of an empty list = block omitted; one element = block present once.
</details>

---

## Level 4 — State

**Lab 18.** Rename `local_file.hello` to `local_file.greeting` in code. Run plan (destroy + create!). Fix it with a `moved` block so plan shows no changes.
<details><summary>Solution</summary>

```hcl
moved {
  from = local_file.hello
  to   = local_file.greeting
}
```
`terraform plan` → `local_file.hello has moved to local_file.greeting`, 0 to add/destroy. Alternative CLI: `terraform state mv local_file.hello local_file.greeting`.
</details>

**Lab 19.** Remove a resource from state without deleting it, then import it back with an `import` block. Then see what happens when your code doesn't match the real object.
<details><summary>Solution</summary>

Not every resource supports import. `local_file` doesn't (`Error: Resource Import Not Implemented`), so use `random_string`, which imports by its value:
```hcl
resource "random_string" "suffix" {
  length = 8
}
output "suffix" { value = random_string.suffix.result }
```
```bash
terraform apply -auto-approve
V=$(terraform output -raw suffix)
terraform state rm random_string.suffix     # Terraform "forgets" it
terraform plan                               # Plan: 1 to add  (it doesn't know it exists)
cat > import.tf <<EOF
import {
  to = random_string.suffix
  id = "$V"
}
EOF
terraform plan     # Plan: 1 to import, 0 to add, 0 to change, 0 to destroy   ✅
terraform apply -auto-approve
```
**Now the important lesson:** repeat it, but before planning add `special = false` to the resource. The plan becomes `1 to import, 1 to add, 1 to destroy` with `special = true -> false # forces replacement`. The import worked, but your **code didn't match reality**, so Terraform would replace the object. With DNS that's a live record being deleted. **Rule: after importing, the plan must show 0 to add/change/destroy before you apply.** (All verified with Terraform 1.17.)
</details>

**Lab 20.** Simulate a stale state lock. In terminal 1 run `terraform apply` (don't answer the prompt). In terminal 2 run `terraform plan`.
<details><summary>Solution</summary>

Terminal 2: `Error acquiring the state lock ... Lock Info: ID: <uuid> ... Operation: OperationTypeApply`.
Answer `no` in terminal 1 and the lock is released. Use `terraform force-unlock <ID>` **only** when you're sure no run is active (e.g. a crashed CI job). `-lock-timeout=60s` makes Terraform wait instead of failing.
</details>

**Lab 21.** Back up the state, corrupt it (delete a resource block from the JSON), observe plan, restore.
<details><summary>Solution</summary>

```bash
cp terraform.tfstate /tmp/state.bak     # or terraform state pull > /tmp/state.bak
# edit terraform.tfstate, delete one resource entry → plan wants to recreate it
cp /tmp/state.bak terraform.tfstate     # or terraform state push /tmp/state.bak
terraform plan                          # back to no changes
```
Remote backends like S3 keep **versions**, so recovery means restoring a previous object version.
</details>

**Lab 22.** Use `lifecycle { prevent_destroy = true }` and try to destroy.
<details><summary>Solution</summary>

`Error: Instance cannot be destroyed ... has lifecycle.prevent_destroy set`. To really delete it, you must first remove the flag in code (a deliberate, reviewed change).
</details>

**Lab 23.** Force a replacement without changing code.
<details><summary>Solution</summary>

```bash
terraform apply -replace='local_file.greeting' -auto-approve
```
</details>

---

## Level 5 — Modules, testing, environments

**Lab 24.** Turn Lab 14 into a module `modules/records` with inputs `zone` and `records` and an output `fqdns`. Call it twice for two zones.
<details><summary>Solution</summary>

```hcl
module "lab" {
  source  = "./modules/records"
  zone    = "example.lab"
  records = { www = { name = "www", type = "A", targets = ["192.0.2.1"] } }
}
module "test" {
  source  = "./modules/records"
  zone    = "example.test"
  records = { api = { name = "api", type = "A", targets = ["192.0.2.2"] } }
}
output "all" { value = concat(module.lab.fqdns, module.test.fqdns) }
```
Run `terraform init` again after adding a module.
</details>

**Lab 25.** Create two workspaces `dev` and `prod`, and use `terraform.workspace` in a file name.
<details><summary>Solution</summary>

```bash
terraform workspace new dev && terraform apply -auto-approve
terraform workspace new prod && terraform apply -auto-approve
terraform workspace list
ls terraform.tfstate.d/      # separate state per workspace
```
</details>

**Lab 26.** Write a `terraform test` file that asserts the FQDN logic from Lab 10.
<details><summary>Solution</summary>

```hcl
# tests/fqdn.tftest.hcl
run "apex" {
  command = plan
  variables { name = "@" }
  assert {
    condition     = output.fqdn == "example.com"
    error_message = "apex wrong"
  }
}
run "sub" {
  command = plan
  assert {
    condition     = output.fqdn == "www.example.com"
    error_message = "sub wrong"
  }
}
```
```bash
terraform test
```
</details>

**Lab 27.** Render a BIND zone file with the [local-practice example](./examples/local-practice/), serve it with BIND and query it.
<details><summary>Solution</summary>

Follow [examples/local-practice/README.md](./examples/local-practice/README.md). Final check:
```bash
dig @127.0.0.1 www.example.lab +noall +answer
# www.example.lab.  300 IN CNAME web.example.lab.
# web.example.lab.  60  IN A     192.0.2.20
# web.example.lab.  60  IN A     192.0.2.21
```
</details>

**Lab 28.** In Lab 27, change `web`'s TTL to 30 and add an `api` A record. Plan, apply, reload BIND, and verify with dig. Then try to add a CNAME at `@`. What stops you?
<details><summary>Solution</summary>

```bash
terraform apply -auto-approve
cp output/example.lab.zone /etc/bind/db.example.lab && rndc reload example.lab
dig @127.0.0.1 api.example.lab +short
```
CNAME at `@` → the variable **validation** fails before anything is changed: "A CNAME is not allowed at the zone apex." Catching mistakes in plan beats breaking production DNS.
</details>

---

## Level 6 — Akamai provider

**Lab 29.** Copy [examples/akamai-edge-dns](./examples/akamai-edge-dns/) to Killercoda and run its tests (mocked provider, no account needed).
<details><summary>Solution</summary>

```bash
cd akamai-edge-dns
terraform init
terraform validate
terraform test     # 4 passed, 0 failed
```
</details>

**Lab 30.** Add a test that fails if any record has a TTL above 86400, and one that checks `www-cname` becomes `www.example.com CNAME`.
<details><summary>Solution</summary>

Look at `rejects_bad_ttl` and `builds_fqdns_and_defaults` in [tests/dns.tftest.hcl](./examples/akamai-edge-dns/tests/dns.tftest.hcl); copy one and change `ttl = 90000`. `expect_failures = [var.records]` makes the run *pass* when validation correctly *fails*.
</details>

**Lab 31.** Run `terraform plan` with a fake `.edgerc` and read the error. Then point to a missing file.
<details><summary>Solution</summary>

```bash
printf '[default]\nclient_secret = abc\nhost = akab-fake.luna.akamaiapis.net\naccess_token = akab-fake\nclient_token = akab-fake\n' > fake.edgerc
cp terraform.tfvars.example terraform.tfvars
terraform plan -var edgerc_path=./fake.edgerc
```
Real output (verified):
```
"title": "Bad request",
"detail": "The host header is not valid service consumer token",
"statusCode": 400
  with data.akamai_contract.this
```
Missing file: `Error: error reading Akamai EdgeGrid configuration: loading config file: open ./missing.edgerc: no such file or directory`. The first API call is the **data source**, so auth problems show up there, before any resource.
</details>

**Lab 32.** Write the Terraform for: apex A (2 IPs), `www` CNAME to `www.example.com.edgekey.net.`, MX (2 servers), SPF TXT, `_dmarc` TXT, CAA — directly with `akamai_dns_record` resources (no module). Validate it.
<details><summary>Solution</summary>

See section 20 of the [Learning Guide](./01_Terraform_Learning_Guide.md). Key points: `name` = FQDN, MX target `"10 mx1.example.com."`, TXT target includes escaped quotes, two A IPs go in **one** resource. `terraform validate` must say "Success!".
</details>

**Lab 33.** Write `import` blocks to adopt an existing zone `example.com` and its `www` CNAME, then generate config.
<details><summary>Solution</summary>

```hcl
import {
  to = akamai_dns_zone.this
  id = "example.com"
}
import {
  to = akamai_dns_record.www
  id = "example.com#www.example.com#CNAME"
}
```
```bash
terraform plan -generate-config-out=generated.tf   # needs real credentials
```
Or with the Akamai CLI: `akamai terraform export-zone --createconfig --importscript example.com`.
</details>

**Lab 34.** (Verbal or real account) Plan a migration of `www.example.com` from an A record (origin IP) to the Akamai CDN with zero downtime.
<details><summary>Solution</summary>

1. Edge hostname and property already active on Akamai **staging**; test with `curl --resolve` / hosts file pointing to the staging edge IP.
2. Lower the `www` TTL from 3600 to 60 (Terraform change), wait **≥ 1 hour** (the old TTL).
3. Change the record set: delete the A, create CNAME → `www.example.com.edgekey.net.` (one PR; plan shows A destroy + CNAME create).
4. Verify: `dig @a1-1.akam.net www.example.com +norecurse`, `dig @8.8.8.8 www.example.com`, `curl -I https://www.example.com` (look for Akamai headers when the Pragma debug headers are sent).
5. Monitor errors and origin traffic; rollback = revert the commit.
6. Raise the TTL back.
</details>

**Lab 35.** Explore real Akamai DNS from the shell.
<details><summary>Solution</summary>

```bash
dig www.akamai.com +noall +answer            # CNAME to edgekey.net, 20s TTL A records
dig akamai.com NS +short                     # aX-YY.akam.net name servers
dig @a9-66.akam.net akamai.com SOA +norecurse   # ask an authoritative server directly (any name from the NS list)
dig www.akamai.com +trace                    # full delegation path
```
</details>

---

### Clean up
```bash
terraform destroy -auto-approve; rm -rf .terraform* terraform.tfstate* output/
```

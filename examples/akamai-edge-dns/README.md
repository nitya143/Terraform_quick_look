# Example: Akamai Edge DNS with Terraform

Manages a **primary Edge DNS zone** and its records through a reusable module.

```
akamai-edge-dns/
├── versions.tf               # Terraform + provider version pins (+ remote backend example)
├── provider.tf               # EdgeGrid auth via ~/.edgerc
├── variables.tf              # group, zone, records map
├── main.tf                   # contract/group lookup, zone, authorities, module call, import examples
├── outputs.tf                # Akamai name servers for the registrar, record list
├── terraform.tfvars.example  # A, CNAME→edgekey, MX, TXT (SPF/DMARC), CAA
├── modules/dns_records/      # for_each over records, FQDN building, validations
└── tests/dns.tftest.hcl      # terraform test with a MOCKED akamai provider
```

## Run the tests without an Akamai account
```bash
terraform init
terraform test          # 4 passed, 0 failed (verified with Terraform 1.17 + akamai provider 12.0)
```

## Use against a real account
1. Create an API client in Akamai Control Center (Identity & Access → API clients) with **DNS — Zone Record Management** read-write access, and save its credentials in `~/.edgerc`.
2. Plan and apply:
   ```bash
   cp terraform.tfvars.example terraform.tfvars   # edit group_name, zone_name, records
   terraform init
   terraform plan -out=tfplan
   terraform apply tfplan
   terraform output akamai_nameservers            # set these at your registrar
   ```
3. Check the records are being served:
   ```bash
   dig +short NS example.com
   dig @a1-1.akam.net www.example.com CNAME +norecurse   # ask the authoritative server directly
   ```

## Things the code teaches (and interviewers ask)
- Record `name` in the Akamai provider is the **FQDN** (`www.example.com`), not `www`. The module builds it.
- TXT targets carry their own quotes: `"\"v=spf1 ... -all\""`.
- MX target format: `"10 mx1.example.com."`.
- `AKAMAICDN` record targets must **not** end with a dot.
- The module re-declares `required_providers` because `akamai` is not a `hashicorp/` provider.
- `for_each` uses a map with **stable keys**, so adding or removing one record never re-creates the others (unlike `count`).
- `prevent_destroy` on the zone protects against an accidental `terraform destroy`.
- Import IDs: zone = `example.com`, record = `example.com#www.example.com#CNAME`.

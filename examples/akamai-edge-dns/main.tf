data "akamai_contract" "this" {
  group_name = var.group_name
}

data "akamai_group" "this" {
  group_name  = var.group_name
  contract_id = data.akamai_contract.this.id
}

resource "akamai_dns_zone" "this" {
  contract       = data.akamai_contract.this.id
  group          = data.akamai_group.this.id
  zone           = var.zone_name
  type           = "primary"
  comment        = "Managed by Terraform"
  sign_and_serve = false

  # A primary zone gets SOA and NS records created automatically.
  # Deleting a zone takes the whole domain offline, so block it.
  lifecycle {
    prevent_destroy = true
  }
}

# The Akamai name servers to configure as NS (delegation) at the registrar.
data "akamai_authorities_set" "this" {
  contract = data.akamai_contract.this.id
}

module "records" {
  source = "./modules/dns_records"

  zone    = akamai_dns_zone.this.zone
  records = var.records
}

# Bring existing records under Terraform without recreating them (Terraform >= 1.5).
# Record import ID format: "<zone>#<fqdn>#<TYPE>"; zone import ID: "<zone>".
#
# import {
#   to = akamai_dns_zone.this
#   id = "example.com"
# }
# import {
#   to = module.records.akamai_dns_record.this["www-cname"]
#   id = "example.com#www.example.com#CNAME"
# }

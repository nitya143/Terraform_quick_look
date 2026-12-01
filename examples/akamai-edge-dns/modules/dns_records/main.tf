terraform {
  required_providers {
    # Non-HashiCorp providers must be declared in every module that uses them,
    # otherwise Terraform looks for "hashicorp/akamai" and fails.
    akamai = {
      source = "akamai/akamai"
    }
  }
}

variable "zone" {
  description = "Zone name, e.g. example.com."
  type        = string
}

variable "records" {
  description = "Records keyed by a stable ID; name is relative to the zone (\"@\" = apex)."
  type = map(object({
    name    = string
    type    = string
    ttl     = optional(number, 300)
    targets = list(string)
  }))

  validation {
    condition = alltrue([
      for r in values(var.records) :
      contains(["A", "AAAA", "CNAME", "MX", "TXT", "CAA", "SRV", "NS", "PTR", "AKAMAICDN"], upper(r.type))
    ])
    error_message = "Unsupported record type in this module."
  }

  validation {
    condition = alltrue([
      for r in values(var.records) : !(upper(r.type) == "CNAME" && r.name == "@")
    ])
    error_message = "A CNAME is not allowed at the zone apex. Use A/AAAA or AKAMAICDN instead."
  }

  validation {
    condition = alltrue([
      for r in values(var.records) : r.ttl >= 30 && r.ttl <= 86400
    ])
    error_message = "TTL must be between 30 and 86400 seconds."
  }
}

locals {
  # The Akamai provider expects the full record name (FQDN without trailing dot).
  fqdn = {
    for k, r in var.records : k => (r.name == "@" ? var.zone : "${r.name}.${var.zone}")
  }
}

resource "akamai_dns_record" "this" {
  for_each = var.records

  zone       = var.zone
  name       = local.fqdn[each.key]
  recordtype = upper(each.value.type)
  ttl        = each.value.ttl
  target     = each.value.targets
}

output "record_fqdns" {
  value = { for k, r in akamai_dns_record.this : k => "${r.name} ${r.recordtype}" }
}

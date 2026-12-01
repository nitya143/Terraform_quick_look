terraform {
  required_version = ">= 1.5.0"

  required_providers {
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

variable "zone_name" {
  type    = string
  default = "example.lab"
}

variable "serial" {
  description = "SOA serial (YYYYMMDDnn). Bump it on every change so secondaries pick it up."
  type        = number
  default     = 2026111501
}

variable "default_ttl" {
  type    = number
  default = 300
}

# Same shape as the Akamai example's `records` variable, so the skills transfer.
variable "records" {
  type = map(object({
    name    = string
    type    = string
    ttl     = optional(number, 300)
    targets = list(string)
  }))

  default = {
    apex-a = {
      name    = "@"
      type    = "A"
      targets = ["192.0.2.10"]
    }
    www-cname = {
      name    = "www"
      type    = "CNAME"
      targets = ["web.example.lab."]
    }
    web-a = {
      name    = "web"
      type    = "A"
      ttl     = 60
      targets = ["192.0.2.20", "192.0.2.21"]
    }
    apex-mx = {
      name    = "@"
      type    = "MX"
      ttl     = 3600
      targets = ["10 mail.example.lab."]
    }
    mail-a = {
      name    = "mail"
      type    = "A"
      targets = ["192.0.2.30"]
    }
    apex-txt = {
      name    = "@"
      type    = "TXT"
      targets = ["\"v=spf1 mx -all\""]
    }
  }

  validation {
    condition = alltrue([
      for r in values(var.records) : !(upper(r.type) == "CNAME" && r.name == "@")
    ])
    error_message = "A CNAME is not allowed at the zone apex."
  }
}

locals {
  # Flatten so each target becomes its own resource record line.
  lines = flatten([
    for k in sort(keys(var.records)) : [
      for t in var.records[k].targets : {
        name   = var.records[k].name
        ttl    = var.records[k].ttl
        type   = upper(var.records[k].type)
        target = t
      }
    ]
  ])
}

resource "local_file" "zone" {
  filename        = "${path.module}/output/${var.zone_name}.zone"
  file_permission = "0644"
  content = templatefile("${path.module}/templates/zone.tftpl", {
    zone        = var.zone_name
    serial      = var.serial
    default_ttl = var.default_ttl
    lines       = local.lines
  })
}

output "zone_file" {
  value = local_file.zone.filename
}

output "record_count" {
  value = length(local.lines)
}

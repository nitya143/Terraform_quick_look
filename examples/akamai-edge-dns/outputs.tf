output "akamai_nameservers" {
  description = "Set these as the NS records for the domain at your registrar."
  value       = data.akamai_authorities_set.this.authorities
}

output "record_fqdns" {
  description = "FQDN and type of every managed record."
  value       = module.records.record_fqdns
}

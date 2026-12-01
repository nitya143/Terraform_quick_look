# Run with:  terraform init && terraform test
# Uses a mocked Akamai provider, so no credentials or API calls are needed.

mock_provider "akamai" {
  mock_data "akamai_contract" {
    defaults = { id = "ctr_1-ABCDE" }
  }
  mock_data "akamai_group" {
    defaults = { id = "grp_12345" }
  }
  mock_data "akamai_authorities_set" {
    defaults = { authorities = ["a1-1.akam.net", "a2-2.akam.net"] }
  }
}

variables {
  group_name = "Test Group"
  zone_name  = "example.com"
  records = {
    apex-a = {
      name    = "@"
      type    = "A"
      targets = ["192.0.2.10"]
    }
    www-cname = {
      name    = "www"
      type    = "cname"
      targets = ["www.example.com.edgekey.net."]
    }
  }
}

run "builds_fqdns_and_defaults" {
  command = plan

  assert {
    condition     = output.record_fqdns["apex-a"] == "example.com A"
    error_message = "Apex record should use the bare zone name."
  }

  assert {
    condition     = output.record_fqdns["www-cname"] == "www.example.com CNAME"
    error_message = "Relative names should be expanded to FQDN and type upper-cased."
  }

  assert {
    condition     = akamai_dns_zone.this.type == "primary"
    error_message = "Zone should be primary."
  }
}

run "nameservers_output" {
  command = apply

  assert {
    condition     = length(output.akamai_nameservers) == 2
    error_message = "Expected the authorities from the data source."
  }
}

run "rejects_cname_at_apex" {
  command = plan

  module {
    source = "./modules/dns_records"
  }

  variables {
    zone = "example.com"
    records = {
      bad = {
        name    = "@"
        type    = "CNAME"
        targets = ["www.example.com.edgekey.net."]
      }
    }
  }

  expect_failures = [var.records]
}

run "rejects_bad_ttl" {
  command = plan

  module {
    source = "./modules/dns_records"
  }

  variables {
    zone = "example.com"
    records = {
      bad = {
        name    = "api"
        type    = "A"
        ttl     = 5
        targets = ["192.0.2.1"]
      }
    }
  }

  expect_failures = [var.records]
}

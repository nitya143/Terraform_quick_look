terraform {
  required_version = ">= 1.5.0"

  required_providers {
    akamai = {
      source  = "akamai/akamai"
      version = "~> 12.0"
    }
  }

  # In a team, keep state remote with locking, e.g.:
  # backend "s3" {
  #   bucket       = "my-tf-state"
  #   key          = "dns/example.com/terraform.tfstate"
  #   region       = "us-east-1"
  #   use_lockfile = true
  # }
}

# Authenticates with Akamai EdgeGrid credentials stored in an .edgerc file:
#
#   [default]
#   client_secret = xxxx
#   host          = akab-xxxx.luna.akamaiapis.net
#   access_token  = akab-xxxx
#   client_token  = akab-xxxx
#
# Never commit .edgerc. In CI, inject the four values from a secret store
# (the provider also supports a `config { ... }` block).
provider "akamai" {
  edgerc         = var.edgerc_path
  config_section = var.edgerc_section
}

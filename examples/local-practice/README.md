# Example: Local DNS practice (no Akamai account needed)

Terraform renders a real **BIND zone file** from a `records` map (the same shape as the Akamai example). You then serve it with BIND and query it with `dig`. This covers the whole loop: code → plan → apply → DNS answer → change → TTL.

## Run in Killercoda (Ubuntu playground)
```bash
# 1. Install tools
apt-get update && apt-get install -y unzip bind9 bind9utils dnsutils
TF_VER=1.9.8
curl -sLo /tmp/tf.zip https://releases.hashicorp.com/terraform/${TF_VER}/terraform_${TF_VER}_linux_amd64.zip
unzip -o /tmp/tf.zip -d /usr/local/bin && terraform version

# 2. Copy this folder (main.tf + templates/zone.tftpl) to ~/local-practice, then:
cd ~/local-practice
terraform init
terraform apply -auto-approve
cat output/example.lab.zone

# 3. Serve it with BIND
named-checkzone example.lab output/example.lab.zone
cp output/example.lab.zone /etc/bind/db.example.lab
cat >> /etc/bind/named.conf.local <<'EOF'
zone "example.lab" { type master; file "/etc/bind/db.example.lab"; };
EOF
named-checkconf && systemctl restart named
dig @127.0.0.1 www.example.lab +noall +answer
dig @127.0.0.1 example.lab MX +short
```

## Change loop (what you'd do with Akamai too)
```bash
# edit a record in main.tf (or pass -var), bump serial
terraform plan                 # read the diff carefully: ~ update, + create, - destroy
terraform apply -auto-approve
cp output/example.lab.zone /etc/bind/db.example.lab && rndc reload example.lab
dig @127.0.0.1 web.example.lab +noall +answer
```
Verified locally: `terraform apply` creates 7 records, the zone parses as valid, and a second `terraform plan` shows no changes.

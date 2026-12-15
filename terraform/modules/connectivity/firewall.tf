# Azure Firewall Premium (manuale §3.2.4): IDPS, DNS proxy, policy gerarchiche.
#
#   fwp-<prefix>-psn   (padre, PSN)  -> regole di base non modificabili dalla PA
#   └── fwp-pa-<prefix>  (figlia, PA) -> regole della PA, valutate dopo quelle PSN

resource "azurerm_public_ip" "firewall" {
  name                = "pip-${var.prefix}-firewall"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

resource "azurerm_firewall_policy" "psn" {
  name                     = "fwp-${var.prefix}-psn"
  location                 = var.location
  resource_group_name      = azurerm_resource_group.hub.name
  sku                      = "Premium"
  threat_intelligence_mode = "Deny"
  tags                     = var.tags

  dns {
    proxy_enabled = true
    servers       = [azurerm_private_dns_resolver_inbound_endpoint.hub.ip_configurations[0].private_ip_address]
  }

  # Policy PSN: IDPS attivo su tutte le firme, lista di bypass vuota.
  intrusion_detection {
    mode = "Deny"
  }

  insights {
    enabled                            = true
    default_log_analytics_workspace_id = var.log_analytics_workspace_id
    retention_in_days                  = 30
  }
}

resource "azurerm_firewall_policy" "pa" {
  name                = "fwp-pa-${var.prefix}"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  sku                 = "Premium"
  base_policy_id      = azurerm_firewall_policy.psn.id
  tags                = var.tags
  # DNS proxy, IDPS e Threat Intelligence sono ereditati dalla policy padre PSN.
}

resource "azurerm_firewall" "hub" {
  name                = "afw-${var.prefix}-hub"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  sku_name            = "AZFW_VNet"
  sku_tier            = "Premium"
  firewall_policy_id  = azurerm_firewall_policy.pa.id
  zones               = ["1", "2", "3"]
  tags                = var.tags

  ip_configuration {
    name                 = "ipconfig"
    subnet_id            = azurerm_subnet.this["AzureFirewallSubnet"].id
    public_ip_address_id = azurerm_public_ip.firewall.id
  }
}

# ----------------------------------------------------------- Regole PSN (padre)
resource "azurerm_firewall_policy_rule_collection_group" "psn_baseline" {
  name               = "rcg-psn-baseline"
  firewall_policy_id = azurerm_firewall_policy.psn.id
  priority           = 100

  network_rule_collection {
    name     = "psn-allow-platform"
    priority = 100
    action   = "Allow"

    rule {
      name                  = "ntp"
      protocols             = ["UDP"]
      source_addresses      = var.spoke_prefixes
      destination_addresses = ["*"]
      destination_ports     = ["123"]
    }

    rule {
      name                  = "azure-monitor"
      protocols             = ["TCP"]
      source_addresses      = var.spoke_prefixes
      destination_addresses = ["AzureMonitor"]
      destination_ports     = ["443"]
    }
  }
}

# ---------------------------------------------------------- Regole PA (figlia)
# Prefisso "pa" nei nomi per distinguerle da quelle PSN (manuale §3.2.4).
resource "azurerm_firewall_policy_rule_collection_group" "pa_web" {
  name               = "pa-rcg-web"
  firewall_policy_id = azurerm_firewall_policy.pa.id
  priority           = 200

  # Network rule (L4): App Gateway -> VM web dello spoke.
  network_rule_collection {
    name     = "pa-net-appgw-to-web"
    priority = 200
    action   = "Allow"

    rule {
      name                  = "appgw-to-web-http"
      protocols             = ["TCP"]
      source_addresses      = [var.hub_subnets["snet-appgw"]]
      destination_addresses = length(var.web_backend_ips) > 0 ? var.web_backend_ips : [var.workload_subnets["snet-web"]]
      destination_ports     = ["80", "443"]
    }
  }

  # Application rule (L7): aggiornamenti del sistema operativo in uscita.
  application_rule_collection {
    name     = "pa-app-os-updates"
    priority = 300
    action   = "Allow"

    rule {
      name             = "ubuntu-updates"
      source_addresses = [var.workload_subnets["snet-web"], var.workload_subnets["snet-mgmt"]]
      destination_fqdns = [
        "archive.ubuntu.com",
        "*.archive.ubuntu.com",
        "security.ubuntu.com",
        "azure.archive.ubuntu.com",
        "esm.ubuntu.com",
        "motd.ubuntu.com",
      ]

      protocols {
        type = "Http"
        port = 80
      }
      protocols {
        type = "Https"
        port = 443
      }
    }

    # Controller Ansible: clone del repository del progetto (solo se configurato).
    dynamic "rule" {
      for_each = length(var.controller_git_fqdns) > 0 ? [1] : []
      content {
        name              = "controller-git"
        source_addresses  = [var.workload_subnets["snet-mgmt"]]
        destination_fqdns = var.controller_git_fqdns

        protocols {
          type = "Https"
          port = 443
        }
      }
    }
  }
}

resource "azurerm_monitor_diagnostic_setting" "firewall" {
  name                           = "diag-to-law"
  target_resource_id             = azurerm_firewall.hub.id
  log_analytics_workspace_id     = var.log_analytics_workspace_id
  log_analytics_destination_type = "Dedicated"

  enabled_log {
    category_group = "allLogs"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}

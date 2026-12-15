# Application Gateway WAF_v2 (manuale §3.2.6): unico punto di esposizione web.
# Configurazione di competenza PSN; la PA consulta i log.

locals {
  https_enabled = var.appgw_ssl_certificate != null
  agw = {
    frontend_ip   = "feip-public"
    port_http     = "port-80"
    port_https    = "port-443"
    backend_pool  = "be-web"
    http_settings = "bhs-web-80"
    probe         = "probe-web"
    listener_http = "lst-http"
    listener_tls  = "lst-https"
    ssl_cert      = "cert-site"
    redirect      = "redir-http-to-https"
  }
}

resource "azurerm_public_ip" "appgw" {
  name                = "pip-${var.prefix}-appgw"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

resource "azurerm_web_application_firewall_policy" "web" {
  name                = "wafp-${var.prefix}-web"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  tags                = var.tags

  policy_settings {
    enabled                     = true
    mode                        = "Prevention"
    request_body_check          = true
    max_request_body_size_in_kb = 128
    file_upload_limit_in_mb     = 100
  }

  managed_rules {
    managed_rule_set {
      type    = "OWASP"
      version = "3.2"
    }
    managed_rule_set {
      type    = "Microsoft_BotManagerRuleSet"
      version = "1.0"
    }
  }
}

resource "azurerm_application_gateway" "web" {
  name                = "agw-${var.prefix}-web"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  firewall_policy_id  = azurerm_web_application_firewall_policy.web.id
  zones               = ["1", "2", "3"]
  tags                = var.tags

  sku {
    name = "WAF_v2"
    tier = "WAF_v2"
  }

  # Per un piccolo sito basta 1 istanza minima; scala fino a 3 sotto carico.
  autoscale_configuration {
    min_capacity = 1
    max_capacity = 3
  }

  gateway_ip_configuration {
    name      = "gwipc"
    subnet_id = azurerm_subnet.this["snet-appgw"].id
  }

  frontend_ip_configuration {
    name                 = local.agw.frontend_ip
    public_ip_address_id = azurerm_public_ip.appgw.id
  }

  frontend_port {
    name = local.agw.port_http
    port = 80
  }

  dynamic "frontend_port" {
    for_each = local.https_enabled ? [1] : []
    content {
      name = local.agw.port_https
      port = 443
    }
  }

  dynamic "ssl_certificate" {
    for_each = local.https_enabled ? [1] : []
    content {
      name     = local.agw.ssl_cert
      data     = filebase64(var.appgw_ssl_certificate.pfx_path)
      password = var.appgw_ssl_certificate.password
    }
  }

  ssl_policy {
    policy_type = "Predefined"
    policy_name = "AppGwSslPolicy20220101S"
  }

  backend_address_pool {
    name         = local.agw.backend_pool
    ip_addresses = var.web_backend_ips
  }

  probe {
    name                = local.agw.probe
    protocol            = "Http"
    host                = var.site_hostname
    path                = "/healthz"
    interval            = 30
    timeout             = 30
    unhealthy_threshold = 3
  }

  backend_http_settings {
    name                  = local.agw.http_settings
    cookie_based_affinity = "Disabled"
    port                  = 80
    protocol              = "Http"
    request_timeout       = 30
    host_name             = var.site_hostname
    probe_name            = local.agw.probe
  }

  http_listener {
    name                           = local.agw.listener_http
    frontend_ip_configuration_name = local.agw.frontend_ip
    frontend_port_name             = local.agw.port_http
    protocol                       = "Http"
    host_name                      = var.site_hostname
  }

  dynamic "http_listener" {
    for_each = local.https_enabled ? [1] : []
    content {
      name                           = local.agw.listener_tls
      frontend_ip_configuration_name = local.agw.frontend_ip
      frontend_port_name             = local.agw.port_https
      protocol                       = "Https"
      host_name                      = var.site_hostname
      ssl_certificate_name           = local.agw.ssl_cert
    }
  }

  dynamic "redirect_configuration" {
    for_each = local.https_enabled ? [1] : []
    content {
      name                 = local.agw.redirect
      redirect_type        = "Permanent"
      target_listener_name = local.agw.listener_tls
      include_path         = true
      include_query_string = true
    }
  }

  # Con HTTPS: la porta 80 fa solo redirect. Senza: la porta 80 serve il sito.
  request_routing_rule {
    name                        = "rr-http"
    priority                    = 100
    rule_type                   = "Basic"
    http_listener_name          = local.agw.listener_http
    backend_address_pool_name   = local.https_enabled ? null : local.agw.backend_pool
    backend_http_settings_name  = local.https_enabled ? null : local.agw.http_settings
    redirect_configuration_name = local.https_enabled ? local.agw.redirect : null
  }

  dynamic "request_routing_rule" {
    for_each = local.https_enabled ? [1] : []
    content {
      name                       = "rr-https"
      priority                   = 110
      rule_type                  = "Basic"
      http_listener_name         = local.agw.listener_tls
      backend_address_pool_name  = local.agw.backend_pool
      backend_http_settings_name = local.agw.http_settings
    }
  }

  depends_on = [azurerm_subnet_route_table_association.appgw]
}

resource "azurerm_monitor_diagnostic_setting" "appgw" {
  name                           = "diag-to-law"
  target_resource_id             = azurerm_application_gateway.web.id
  log_analytics_workspace_id     = var.log_analytics_workspace_id
  log_analytics_destination_type = "AzureDiagnostics" # la query WAF del manuale legge AzureDiagnostics

  enabled_log {
    category_group = "allLogs"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}

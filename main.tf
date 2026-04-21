##############################################################
# GCP Infrastructure - Terraform Configuration
# Based on: iamabdul project (student-00468)
# Region: us-central1
##############################################################

terraform {
  required_version = ">= 1.3.0"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

##############################################################
# VARIABLES
##############################################################

variable "project_id" {
  description = "GCP Project ID"
  type        = string
  default     = "student-00468"
}

variable "region" {
  description = "GCP Region"
  type        = string
  default     = "us-central1"
}

variable "db_password" {
  description = "MySQL root password for Cloud SQL"
  type        = string
  sensitive   = true
}


##############################################################
# 1. NETWORKING LAYER - VPC Design
##############################################################

resource "google_compute_network" "iamabdul_vpc" {
  name                    = "iamabdul-vpc"
  auto_create_subnetworks = false
  mtu                     = 1460
  routing_mode            = "REGIONAL"
}

# Public Subnet - 10.0.1.0/24
resource "google_compute_subnetwork" "public_subnet" {
  name          = "public-subnet"
  ip_cidr_range = "10.0.1.0/24"
  region        = var.region
  network       = google_compute_network.iamabdul_vpc.id
  stack_type    = "IPV4_ONLY"
}

# Private Subnet - 10.0.2.0/24
resource "google_compute_subnetwork" "private_subnet" {
  name                     = "private-subnet"
  ip_cidr_range            = "10.0.2.0/24"
  region                   = var.region
  network                  = google_compute_network.iamabdul_vpc.id
  stack_type               = "IPV4_ONLY"
  private_ip_google_access = true
}

# Firewall Rule: allow-http-https
# Allows inbound HTTP/HTTPS from Google Load Balancer IP ranges
resource "google_compute_firewall" "allow_http_https" {
  name    = "allow-http-https"
  network = google_compute_network.iamabdul_vpc.name

  direction = "INGRESS"
  priority  = 1000

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }

  source_ranges = [
    "130.211.0.0/22",
    "35.191.0.0/16"
  ]
}

# Firewall Rule: allow-internal
# Allows all internal traffic within the VPC (10.0.0.0/8)
resource "google_compute_firewall" "allow_internal" {
  name    = "allow-internal"
  network = google_compute_network.iamabdul_vpc.name

  direction = "INGRESS"
  priority  = 1000

  allow {
    protocol = "all"
  }

  source_ranges = ["10.0.0.0/8"]
}

# Cloud Router (required for NAT)
resource "google_compute_router" "iamabdul_router" {
  name    = "iamabdul-router"
  region  = var.region
  network = google_compute_network.iamabdul_vpc.id
}

# Cloud NAT Gateway
resource "google_compute_router_nat" "iamabdul_nat" {
  name                               = "iamabdul-nat"
  router                             = google_compute_router.iamabdul_router.name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"

  subnetwork {
    name                    = google_compute_subnetwork.private_subnet.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }
}

# Private subnet route (via NAT)
resource "google_compute_route" "private_subnet_route" {
  name             = "private-subnet-route"
  dest_range       = "0.0.0.0/0"
  network          = google_compute_network.iamabdul_vpc.name
  next_hop_gateway = "default-internet-gateway"
  priority         = 1000
}


##############################################################
# 2. COMPUTE LAYER - VM Instances
##############################################################

# Web Server 1 - us-central1-a (public subnet)
resource "google_compute_instance" "web_server_1" {
  name         = "iamabdul-web-server-1"
  machine_type = "e2-medium"
  zone         = "us-central1-a"

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-11"
      size  = 20
    }
  }

  network_interface {
    network    = google_compute_network.iamabdul_vpc.id
    subnetwork = google_compute_subnetwork.public_subnet.id

    access_config {
      # Ephemeral public IP
    }
  }

  metadata_startup_script = <<-EOF
    #!/bin/bash
    apt-get update
    apt-get install -y apache2
    systemctl start apache2
    systemctl enable apache2
    echo "<h1>Web Server 1 - $(hostname)</h1>" > /var/www/html/index.html
  EOF

  tags = ["http-server", "https-server"]
}

# Web Server 2 - us-central1-b (public subnet)
resource "google_compute_instance" "web_server_2" {
  name         = "iamabdul-web-server-2"
  machine_type = "e2-medium"
  zone         = "us-central1-b"

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-11"
      size  = 20
    }
  }

  network_interface {
    network    = google_compute_network.iamabdul_vpc.id
    subnetwork = google_compute_subnetwork.public_subnet.id

    access_config {
      # Ephemeral public IP
    }
  }

  metadata_startup_script = <<-EOF
    #!/bin/bash
    apt-get update
    apt-get install -y apache2
    systemctl start apache2
    systemctl enable apache2
    echo "<h1>Web Server 2 - $(hostname)</h1>" > /var/www/html/index.html
  EOF

  tags = ["http-server", "https-server"]
}


##############################################################
# 3. LOAD BALANCING
##############################################################

# Unmanaged Instance Group 1 (web-server-1)
resource "google_compute_instance_group" "web_instance_group_1" {
  name      = "iamabdul-web-instance-group"
  zone      = "us-central1-a"
  network   = google_compute_network.iamabdul_vpc.id

  instances = [
    google_compute_instance.web_server_1.id
  ]

  named_port {
    name = "http"
    port = 80
  }
}

# Unmanaged Instance Group 2 (web-server-2)
resource "google_compute_instance_group" "web_instance_group_2" {
  name      = "iamabdul-web-instance-group2"
  zone      = "us-central1-b"
  network   = google_compute_network.iamabdul_vpc.id

  instances = [
    google_compute_instance.web_server_2.id
  ]

  named_port {
    name = "http"
    port = 80
  }
}

# Health Check
resource "google_compute_health_check" "http_health_check" {
  name               = "iamabdul-http-health-check"
  check_interval_sec = 10
  timeout_sec        = 5

  http_health_check {
    port = 80
  }
}

# Backend Service (Internal Application LB)
resource "google_compute_region_backend_service" "web_backend" {
  name                  = "iamabdul-backend-service"
  region                = var.region
  protocol              = "HTTP"
  load_balancing_scheme = "INTERNAL_MANAGED"
  health_checks         = [google_compute_health_check.http_health_check.id]

  backend {
    group           = google_compute_instance_group.web_instance_group_1.id
    balancing_mode  = "UTILIZATION"
    capacity_scaler = 1.0
  }

  backend {
    group           = google_compute_instance_group.web_instance_group_2.id
    balancing_mode  = "UTILIZATION"
    capacity_scaler = 1.0
  }
}

# URL Map
resource "google_compute_region_url_map" "web_url_map" {
  name            = "iamabdul-url-map"
  region          = var.region
  default_service = google_compute_region_backend_service.web_backend.id
}

# HTTP Target Proxy
resource "google_compute_region_target_http_proxy" "http_proxy" {
  name    = "iamabdul-http-proxy"
  region  = var.region
  url_map = google_compute_region_url_map.web_url_map.id
}

# Forwarding Rule (Internal LB Frontend)
resource "google_compute_forwarding_rule" "iamabdul_lb" {
  name                  = "iamabdul-lb"
  region                = var.region
  load_balancing_scheme = "INTERNAL_MANAGED"
  target                = google_compute_region_target_http_proxy.http_proxy.id
  network               = google_compute_network.iamabdul_vpc.id
  subnetwork            = google_compute_subnetwork.public_subnet.id
  port_range            = "80"
  ip_protocol           = "TCP"
}


##############################################################
# 4. DATA LAYER - Cloud SQL (MySQL 8.4)
##############################################################

resource "google_sql_database_instance" "iamabdul_db" {
  name             = "iamabdul-db"
  database_version = "MYSQL_8_0"
  region           = var.region

  settings {
    tier              = "db-f1-micro"
    availability_type = "ZONAL"
    disk_size         = 10
    disk_type         = "PD_SSD"

    ip_configuration {
      ipv4_enabled    = false
      private_network = google_compute_network.iamabdul_vpc.id
    }

    backup_configuration {
      enabled            = true
      binary_log_enabled = true
      start_time         = "02:00"
    }

    maintenance_window {
      day          = 7
      hour         = 3
      update_track = "stable"
    }
  }

  deletion_protection = false
}

resource "google_sql_user" "root_user" {
  name     = "root"
  instance = google_sql_database_instance.iamabdul_db.name
  password = var.db_password
}


##############################################################
# 5. SECURITY
##############################################################

# Service Account for application VMs
resource "google_service_account" "app_service_account" {
  account_id   = "student245605221"
  display_name = "student245605221"
  description  = "Service account for application workloads"
}

# Grant Secret Manager Viewer role to the service account
resource "google_project_iam_member" "secret_manager_viewer" {
  project = var.project_id
  role    = "roles/secretmanager.viewer"
  member  = "serviceAccount:${google_service_account.app_service_account.email}"
}

# Store DB password as a secret
resource "google_secret_manager_secret" "db_password_secret" {
  secret_id = "iamabdul-db-password"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "db_password_version" {
  secret      = google_secret_manager_secret.db_password_secret.id
  secret_data = var.db_password
}


##############################################################
# 6. MONITORING & LOGGING
##############################################################

# Uptime Check for web servers
resource "google_monitoring_uptime_check_config" "http_uptime_check" {
  display_name = "iamabdul-http-uptime-check"
  timeout      = "10s"
  period       = "60s"

  http_check {
    path         = "/"
    port         = 80
    use_ssl      = false
    validate_ssl = false
  }

  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.project_id
      host       = google_compute_forwarding_rule.iamabdul_lb.ip_address
    }
  }
}

# Alerting Policy - High CPU on VMs
resource "google_monitoring_alert_policy" "high_cpu_alert" {
  display_name = "iamabdul-high-cpu-alert"
  combiner     = "OR"

  conditions {
    display_name = "VM CPU utilization above 80%"

    condition_threshold {
      filter          = "resource.type = \"gce_instance\" AND metric.type = \"compute.googleapis.com/instance/cpu/utilization\""
      duration        = "60s"
      comparison      = "COMPARISON_GT"
      threshold_value = 0.8

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MEAN"
      }
    }
  }

  notification_channels = []

  alert_strategy {
    auto_close = "1800s"
  }
}

# Log-based metric for error tracking
resource "google_logging_metric" "error_log_metric" {
  name   = "iamabdul-error-log-metric"
  filter = "severity=ERROR AND resource.type=\"gce_instance\""

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
    display_name = "VM Error Log Count"
  }
}


##############################################################
# OUTPUTS
##############################################################

output "vpc_name" {
  description = "VPC Network name"
  value       = google_compute_network.iamabdul_vpc.name
}

output "public_subnet_cidr" {
  description = "Public subnet CIDR"
  value       = google_compute_subnetwork.public_subnet.ip_cidr_range
}

output "private_subnet_cidr" {
  description = "Private subnet CIDR"
  value       = google_compute_subnetwork.private_subnet.ip_cidr_range
}

output "web_server_1_ip" {
  description = "Web Server 1 external IP"
  value       = google_compute_instance.web_server_1.network_interface[0].access_config[0].nat_ip
}

output "web_server_2_ip" {
  description = "Web Server 2 external IP"
  value       = google_compute_instance.web_server_2.network_interface[0].access_config[0].nat_ip
}

output "load_balancer_ip" {
  description = "Internal Load Balancer IP"
  value       = google_compute_forwarding_rule.iamabdul_lb.ip_address
}

output "cloud_sql_instance_name" {
  description = "Cloud SQL instance name"
  value       = google_sql_database_instance.iamabdul_db.name
}

output "service_account_email" {
  description = "Application service account email"
  value       = google_service_account.app_service_account.email
}

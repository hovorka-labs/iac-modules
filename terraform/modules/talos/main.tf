resource "talos_machine_secrets" "this" {}

data "talos_client_configuration" "this" {
  cluster_name         = var.cluster.name
  client_configuration = talos_machine_secrets.this.client_configuration
  nodes                = [for ip in local.talos_api_ips : ip]
  endpoints            = local.control_plane_ips
}

data "talos_machine_configuration" "this" {
  for_each = var.nodes

  cluster_name     = var.cluster.name
  cluster_endpoint = "https://${local.cluster_endpoint}:6443"
  machine_type     = each.value.machine_type
  machine_secrets  = talos_machine_secrets.this.machine_secrets
  config_patches   = local.node_config_patches[each.key]
}

resource "talos_machine_configuration_apply" "this" {
  for_each = var.nodes

  node                        = local.talos_api_ips[each.key]
  apply_mode                  = each.value.apply_mode
  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.this[each.key].machine_configuration
}

resource "talos_machine_bootstrap" "this" {
  depends_on = [
    talos_machine_configuration_apply.this,
  ]

  node                 = local.first_control_plane_api_ip
  client_configuration = talos_machine_secrets.this.client_configuration
}

data "talos_cluster_health" "this" {
  depends_on = [
    talos_machine_configuration_apply.this,
    talos_machine_bootstrap.this,
  ]

  skip_kubernetes_checks = true
  client_configuration   = data.talos_client_configuration.this.client_configuration
  control_plane_nodes    = local.control_plane_ips
  worker_nodes           = local.worker_ips
  endpoints              = data.talos_client_configuration.this.endpoints

  timeouts = {
    read = "5m"
  }
}

resource "talos_cluster_kubeconfig" "this" {
  depends_on = [
    talos_machine_bootstrap.this,
    data.talos_cluster_health.this,
  ]

  node                 = local.first_control_plane_api_ip
  client_configuration = talos_machine_secrets.this.client_configuration

  timeouts = {
    read = "1m"
  }
}

# data.talos_cluster_health above runs with skip_kubernetes_checks = true on
# purpose - this cluster disables kube-proxy in favor of Cilium
# (var.cluster.disable_kube_proxy), so nodes never report Ready, and a full
# Kubernetes-level health check would hang until Cilium is applied, several
# modules later in the consuming environment's dependency graph. But that
# leaves a real gap: Talos itself can be healthy (etcd quorum, kubelet up)
# moments before kube-apiserver is actually accepting connections on 6443 -
# confirmed live, a fresh apply hit "connection refused" on the VIP from the
# very next module (proxmox_csi_plugin's helm_release) because nothing had
# ever actually checked API-server reachability specifically. This closes
# that one gap without waiting on anything CNI-dependent: a plain TCP/TLS
# connect loop against the same endpoint already baked into every machine
# config (local.cluster_endpoint), nothing more.
resource "null_resource" "wait_for_kubernetes_api" {
  depends_on = [talos_cluster_kubeconfig.this]

  triggers = {
    cluster_endpoint = local.cluster_endpoint
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -eu
      for i in $(seq 1 60); do
        if curl -sk --max-time 5 "https://${local.cluster_endpoint}:6443/version" >/dev/null 2>&1; then
          echo "Kubernetes API reachable at ${local.cluster_endpoint}:6443"
          exit 0
        fi
        echo "Waiting for Kubernetes API at ${local.cluster_endpoint}:6443 to become reachable ($i/60)..."
        sleep 5
      done
      echo "Kubernetes API at ${local.cluster_endpoint}:6443 did not become reachable in time" >&2
      exit 1
    EOT
  }
}

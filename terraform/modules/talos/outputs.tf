output "talosconfig" {
  description = "Talos client configuration for talosctl"
  value       = data.talos_client_configuration.this.talos_config
  sensitive   = true
}

output "kubeconfig" {
  description = "Kubernetes configuration for kubectl"
  value       = talos_cluster_kubeconfig.this.kubeconfig_raw
  sensitive   = true
}

# Consuming environments should depend_on this (not just this module as a
# whole) for anything that talks to the Kubernetes API directly - a
# helm_release or kubernetes_* resource, for example. module.talos_cluster
# alone only guarantees Talos itself is healthy, not that kube-apiserver is
# accepting connections yet - see null_resource.wait_for_kubernetes_api's
# own comment in main.tf for why that gap is real and how this closes it.
output "kubernetes_api_ready" {
  description = "Depend on this, not just the module, for anything that needs kube-apiserver actually reachable"
  value       = null_resource.wait_for_kubernetes_api.id
}

output "machine_configs" {
  description = "Generated machine configuration for each node"
  value = {
    for name, node in var.nodes : name => data.talos_machine_configuration.this[name].machine_configuration
  }
  sensitive = true
}

output "nodes" {
  description = "Per-node Talos API endpoint, role, and target installer image - consumed by scripts/talos.sh at the repo root"
  value = {
    for name, node in var.nodes : name => {
      talos_api_ip        = local.talos_api_ips[name]
      machine_type        = node.machine_type
      installer_image_url = node.installer_image_url
    }
  }
}

output "controlplane_ips" {
  description = "Talos API IPs of every control plane node"
  value       = local.control_plane_ips
}

output "worker_ips" {
  description = "Talos API IPs of every worker node"
  value       = local.worker_ips
}

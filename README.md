# vSphere + MicroK8s Automation (Full Stack)

This project fully automates the lifecycle of a **MicroK8s** node on **vSphere**. It handles VM provisioning, MicroK8s installation, certificate patching, vSphere CPI/CSI integration, and the Observability stack.

It is designed to be **idempotent**: you can run the playbook multiple times, and it will only execute steps that are missing or explicitly forced.

---

## 🚀 Capabilities

1.  **Smart VM Provisioning**: Creates Ubuntu VMs, ensures correct hardware versions, and sets advanced attributes (`disk.EnableUUID`). Skips if the VM exists and hardware matches.
2.  **MicroK8s Setup**: Installs Snaps, configures the external cloud provider, and patches `kubeconfig`.
3.  **Certificate Fixes**: Generates a local CA and refreshes certificates to ensure stability (fixes common MicroK8s cert refresh issues).
4.  **vSphere Integration**:
    *   **CPI**: Deploys the Cloud Provider Interface for correct NodeID and topology awareness.
    *   **CSI**: Deploys the Container Storage Interface for persistent volumes on vSphere Datastores.
    *   **Path Patching**: Automatically patches CSI drivers to work with MicroK8s Snap paths (`/var/snap/...`).
5.  **Observability**: Enables Prometheus/Grafana with custom overrides to use vSphere StorageClasses for persistence.
6.  **portainer**: Enables Portainer from the community add-ons.

---

## 🛠️ The 6-Step Workflow

### Step 1: Provision vSphere VM
*   Checks if the VM exists.
*   **Idempotency**: If VM exists and CPU/RAM match variables, it skips provisioning.
*   **Action**: Downloads OVA, deploys VM, upgrades Virtual Hardware, sets `disk.EnableUUID=TRUE`, and waits for IP.

### Step 2: Install MicroK8s
*   Updates OS packages.
*   Installs `microk8s` and `kubectl` snaps.
*   Configures `--cloud-provider=external` flags.

### Step 3: Local CA Patch (MicroK8s Workaround)
*   **Context**: Fixes issues where the default embedded CA cannot be easily refreshed or trusted by internal addons.
*   **Action**: Generates a local root CA, refreshes MicroK8s certs, and reboots the node.
*   **Idempotency**: Checks for a specific marker file. Skips if already patched.

### Step 4: Deploy vSphere CPI/CSI
*   **CPI**: Labels/taints the node, deploys the Cloud Controller Manager.
*   **CSI**: Deploys the vSphere CSI driver and creates the `StorageClass`.
*   **Fixes**: Patches the CSI DaemonSet to use `/var/snap/microk8s/common/var/lib/kubelet` instead of standard paths.
*   **Idempotency**: Checks if the vSphere `StorageClass` exists. If yes, it assumes integration is complete and skips.

### Step 5: Enable Observability
*   Enables the `observability` addon (Prometheus, Grafana, AlertManager).
*   Injects a custom `observability-overrides.yaml` to force PVCs to use the vSphere StorageClass.
*   **Idempotency**: Checks `microk8s status`. Skips if the addon is already "enabled".

### Step 6: Enable portainer
*   Enables the `portainer` addon. 
*   **Idempotency**: Checks `microk8s status`. Skips if the addon is already "enabled".

---

## ⚙️ Configuration

### 1. Inventory & Variables (`inventory.yml`)

```yaml
all:
  vars:
    ansible_python_interpreter: /usr/bin/python3.10

    # --- vCenter Config ---
    vcenter_hostname: "vcsa.lab.local"
    vsphere_datacenter: "DC1"
    vsphere_cluster: "Cluster1"
    vsphere_target_datastore: "vsanDatastore"
    # Network Mapping: "OVF Name": "vSphere PortGroup"
    vsphere_network: "VM Network" 

    # --- VM Specs ---
    vm_name: "microk8s-node-01"
    vm_num_cpus: 4
    vm_memory_mb: 8192
    ubuntu_version: "jammy" # 22.04

    # --- MicroK8s / CSI ---
    cluster_id: "microk8s-cluster"
    csi_version: "v3.6.0"
    
    # Storage Policy & Class to create
    vsphere_storage_tag_category: "k8s-storage"
    vsphere_storage_tag_name: "microk8s-ds"
    vsphere_storage_policy_name: "microk8s-storage-policy"
    vsphere_storageclass_name: "vsphere-csi-sc"

    # --- Control Flags (Idempotency Overrides) ---
    # Set these to true via CLI (-e) or here to force re-runs of specific steps
    force_vm_provision: false
    force_ca_refresh: false
    force_vsphere_integration: false
    force_observability: false

  children:
    local:
      hosts:
        localhost:
          ansible_connection: local
```

### 2. Secrets (vars/all/vault.yml)
Use Ansible Vault to store credentials:
```yaml
vault_vcenter_username: "administrator@vsphere.local"
vault_vcenter_password: "SuperSecretPassword!"
```
## 📋 Prerequisites
- *Ansible*: 2.12+
- *Python*: 3.10+ (with `pyvmomi`, `requests`, `kubernetes`, `netaddr`)
- *Collections*:
```bash
ansible-galaxy collection install community.vmware kubernetes.core community.general
```
Use the provided ansible-venv directory to create the necessary virtual env. Change to the directory and run the `setup_env.sh` utility script, then activate the virtual env.

```bash
cd ansible-venv
./setup_env.sh
cd ..
source ansible-venv/.venv/bin/activate
```

## 🏃 Usage
### Standard Run (Idempotent)
Runs all steps. Skips tasks that are already completed.

```bash
ansible-playbook -i inventory.yml main.yml --ask-vault-pass
```

### Forcing a Step
If you need to repair a specific part (e.g., the CSI installation failed or you want to redeploy it), use the force variables:

```bash
# Example: Force re-deployment of CPI and CSI only
ansible-playbook -i inventory.yml main.yml --ask-vault-pass \
  -e "force_vsphere_integration=true" --tags "step4"
```

## 🔍 Technical Details
### Why the "Local CA" step?

MicroK8s certificates are sometimes tied to the initial IP or lack specific X509 extensions needed for internal communication when the node creates new Service IPs. By generating a controlled Local CA (Step 3) and running microk8s `refresh-certs`, we ensure the API server and addons (like Metrics Server and Prometheus) can communicate securely without "x509: certificate signed by unknown authority" errors.

### Why the "Kubelet Path" patch?

On Snap-based installs, the Kubelet's real root is `/var/snap/microk8s/common/var/lib/kubelet`.
Standard vSphere CSI manifests assume `/var/lib/kubelet`.
Without our patch, the CSI driver mounts volumes to the wrong path on the host, and Pods fail to start with `target .../globalmount not pre-created`.

## 🛠️ Troubleshooting
### VM restarts unexpectedly?
Ensure `vm_num_cpus` and `vm_memory_mb` in inventory match the actual VM state. If they differ, the playbook reconfigures (and powers off) the VM to match the desired state.

### CSI Pods CrashLoopBackOff?
Check `microk8s kubectl -n vmware-system-csi logs -l app=vsphere-csi-node`. If you see "permission denied" or socket errors, verify the kubelet path patch in Step 4 was applied correctly.

### Observability pods pending?
Check if the PVCs are bound: `microk8s kubectl -n observability get pvc`. If they are `Pending`, check microk8s `kubectl describe pvc ...` to ensure the StorageClass `vsphere-csi-sc` exists and is working.

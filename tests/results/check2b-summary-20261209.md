# Check 2b: Substrate v1.0.1 microVM on GKE without privileged (09.12.2026)

Cluster check-01, GKE 1.37.1-gke.2097002, node pool kvm c3-standard-4 with nested virtualization.

Proven:
- Worker pod privileged=false, allowPrivilegeEscalation=false, no hostPID/hostNetwork/hostIPC,
  no hostPath /dev/kvm. It requests ate.dev/kvm: 1 (device plugin, node capacity 4096). (02)
- Actor kernel 6.18.56, node kernel 6.18.53+. (04)
- Node runs cloud-hypervisor + virtiofsd under /var/lib/ate/actors/<id>/; api socket clh-api-restore.sock. (06)
- count 1,2 -> suspend -> resume on a different worker pod -> count 3, same boot_id. (04, 05)
- Resume 1.3-1.6 s, suspend 0.8 s, wall time of the CLI call incl. port-forward. Not a latency benchmark.
- Golden template snapshot in GCS: 6 objects, 20.7 MiB (memory-ranges 21 MB). (06)

Snapshot in object storage (07, 08):
- Default suspend is async: snapshot stays on the node, upload ~5 min later, actor pinned 30 min
  (docs/reference/api-guide.md:704-709). That is why the first async suspend showed no actor object.
- suspend --mode=sync: 1.85 s CLI time, actor snapshot in GCS at once (6 objects, memory-ranges 21 MB),
  state COMPLETED.
- After detach (15:38:10, locality gone) resume restored from GCS: count 4 -> 5, same boot_id.
  atelet "Restore timing breakdown": manifest_fetch 0.30 s, download 0.69 s, worker_restore 0.16 s,
  total 1.15 s (one actor, 21 MB, one node, same zone as the bucket).

NOT proven:
- sys_vendor/product: /sys/class/dmi not present in the guest, so no DMI evidence (kernel + host
  cloud-hypervisor process are the VM evidence).
- Restore on a different node (quota 12 vCPU allows only one C3 node). GCS restore itself is proven.

Install traps hit: no --context (attempt 1); bundled Postgres scheduled on C3, pd-standard not allowed
on C3 (attempt 2). Fix: taint ate.dev/sandboxClass=microvm:NoSchedule on the kvm pool. Image must be pinned
by digest in ActorTemplate.

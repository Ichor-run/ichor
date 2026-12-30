# Snapshot protocol v1

Wire models and closed enums live in [sync_protocol](../sync_protocol/lib.blood). All digests are lowercase hexadecimal. Merkle functions take leaf hashes, except merkle_leaf_hash, which takes the canonical record text. The canonical record sets journal_root to the empty string.

## Publication

Register the node and repository, then issue a lease for the authenticated node. Start with epoch 1, seq 1, an empty base_root and empty expected_refs. For subsequent publications, send the prior refs including generations and tombstones, copy the prior root to base_root, and increment seq by one. The hub derives base_seq as seq minus one. Leave journal_root empty for the hub to compute it, or send the expected root to require a match.

Export full ref names under refs/heads or refs/tags. Put chunks and LFS objects in the object directory under their digest names. Use git or lfs for stage_object kind. Send a full bundle followed by any ordered deltas. The browser projection uses a short default branch name. The first receipt takes an empty proof. For later receipts, pass consistency_proof with the previous sequence to acknowledge. Use HMAC verification in a trusted context only.

## Reading and recovery

Authenticate nodes and check repository access in the application before local catalog reads. get_projection reads SQLite alone. Public pack export and publication verification use a temporary bare Git repository. A public fork shares the source pool, starts its own journal at seq 1 and retains the source sequence in ForkIntent. A local reconcile stores conflicts in ichor-sync.db inside the bare repository. A failed commit_publication returns a receipt with ok false and an error.

## Public signatures

### Wire types

```blood
pub struct RefEntry
pub struct BundleChunkRef
pub enum BundleKind
pub struct BundleManifest
pub struct LfsObjectRef
pub struct BrowserFileEntry
pub struct BrowserCommitEntry
pub struct BrowserProjection
pub struct SnapshotManifest
pub struct SyncLease
pub struct PublishProposal
pub struct PublishReceipt
pub struct ForkIntent
pub enum OutboundVerb
pub struct OutboundEnvelope
pub fn is_valid_outbound_verb(verb: str) -> bool
```

### Journal

```blood
pub fn canonical_record(manifest: SnapshotManifest) -> str
pub fn merkle_leaf_hash(record: str) -> str
pub fn merkle_parent_hash(left: str, right: str) -> str
pub fn compute_merkle_root(leaf_hashes: [str]) -> str
pub fn build_consistency_proof(leaf_hashes: [str], old_size: u64) -> Vec<str>
pub fn verify_consistency_proof(old_size: u64, new_size: u64, old_root: str, new_root: str, proof: [str]) -> bool
pub fn sign_tree_head(secret: str, repo_id: str, seq: i64, epoch: i64, root: str) -> str
pub fn verify_tree_head(secret: str, repo_id: str, seq: i64, epoch: i64, root: str, signature: str) -> bool
```

### Local publisher and reconciliation

```blood
pub struct SyncLocalStore
pub fn SyncLocalStore.open_and_migrate(file: str) -> SyncLocalStore needs { std.sys.Fs } fails { forge.Error }
pub fn SyncLocalStore.close(move s: SyncLocalStore) needs { std.sys.Fs }
pub fn SyncLocalStore.conflict_count(mut s: SyncLocalStore) -> i64 needs { std.sys.Fs } fails { forge.Error }
pub fn scan_pre_publish_secrets(bare_repo_path: str, ref_name: str) -> Vec<str> needs { netffi.RawNet } fails { forge.Error }
pub fn export_snapshot_bundle(bare_repo_path: str, exported_refs: [str], prereq_oids: [str], out_dir: str, chunk_bytes: u64 = 8_388_608) -> sync_protocol.BundleManifest needs { std.sys.Fs, netffi.RawNet } fails { forge.Error }
pub fn generate_browser_projection(bare_repo_path: str, default_branch: str, max_files: u64 = 64) -> sync_protocol.BrowserProjection needs { netffi.RawNet } fails { forge.Error }
pub struct ReconcileResult
pub fn reconcile_hub_snapshot(bare_repo_path: str, bundle_paths: [str], remote_refs: [sync_protocol.RefEntry]) -> ReconcileResult needs { std.sys.Fs, netffi.RawNet } fails { forge.Error }
```

### Persistent outbox

```blood
pub fn SyncLocalStore.queue_publication(mut s: SyncLocalStore, repo: str, object_dir: str, proposal: sync_protocol.PublishProposal) -> str needs { std.sys.Fs, netffi.RawNet } fails { forge.Error }
pub fn SyncLocalStore.pending_publication(mut s: SyncLocalStore, repo_id: str) -> Option<sync_protocol.PublishProposal> needs { std.sys.Fs } fails { forge.Error }
pub fn SyncLocalStore.object_path(mut s: SyncLocalStore, digest: str) -> str needs { std.sys.Fs } fails { forge.Error }
pub fn SyncLocalStore.acknowledge(mut s: SyncLocalStore, id: str, receipt: sync_protocol.PublishReceipt, key: str, proof: [str]) needs { std.sys.Fs } fails { forge.Error }
```

### Hub catalog and public export

```blood
pub struct HubStore
pub fn HubStore.open_and_migrate(file: str, signing_key: str) -> HubStore needs { std.sys.Fs } fails { forge.Error }
pub fn HubStore.close(move s: HubStore) needs { std.sys.Fs }
pub fn HubStore.register_node(mut s: HubStore, node_id: str, owner: str, display_name: str, machine_class: str, token_hash: str) needs { std.sys.Fs } fails { forge.Error }
pub fn HubStore.register_repository(mut s: HubStore, repo_id: str, owner: str, name: str, visibility: str, node_id: str) needs { std.sys.Fs } fails { forge.Error }
pub fn HubStore.issue_lease(mut s: HubStore, repo_id: str, node_id: str, epoch: i64, expires_at: i64) -> sync_protocol.SyncLease needs { std.sys.Fs } fails { forge.Error }
pub fn HubStore.rotate_epoch(mut s: HubStore, repo_id: str, epoch: i64, new_node_id: str) needs { std.sys.Fs } fails { forge.Error }
pub fn HubStore.stage_object(mut s: HubStore, repo_id: str, kind: str, digest: str, file: str, now_s: i64) needs { std.sys.Fs, netffi.RawNet } fails { forge.Error }
pub fn HubStore.mark_deleting(mut s: HubStore, repo_id: str, digest: str) -> bool needs { std.sys.Fs } fails { forge.Error }
pub fn HubStore.finish_delete(mut s: HubStore, repo_id: str, digest: str) needs { std.sys.Fs } fails { forge.Error }
pub fn HubStore.pinned_path(mut s: HubStore, repo_id: str, digest: str) -> str needs { std.sys.Fs } fails { forge.Error }
pub fn HubStore.stored_bytes(mut s: HubStore) -> i64 needs { std.sys.Fs } fails { forge.Error }
pub fn HubStore.get_snapshot(mut s: HubStore, owner: str, name: str) -> Option<sync_protocol.SnapshotManifest> needs { std.sys.Fs } fails { forge.Error }
pub fn HubStore.get_projection(mut s: HubStore, owner: str, name: str) -> Option<sync_protocol.BrowserProjection> needs { std.sys.Fs } fails { forge.Error }
pub fn HubStore.outbound(mut s: HubStore, node_id: str) -> Vec<sync_protocol.OutboundEnvelope> needs { std.sys.Fs } fails { forge.Error }
pub fn create_fork_intent(mut store: HubStore, source_owner: str, source_name: str, target_owner: str, target_name: str, target_node_id: str, now_s: i64) -> sync_protocol.ForkIntent needs { std.sys.Fs, netffi.RawNet } fails { forge.Error }
pub fn export_readonly_public_pack(mut store: HubStore, owner: str, name: str, out_bundle_path: str) needs { std.sys.Fs, netffi.RawNet } fails { forge.Error }
```

### Publication and proofs

```blood
pub fn HubStore.consistency_proof(mut s: HubStore, repo_id: str, old_size: u64) -> Vec<str> needs { std.sys.Fs } fails { forge.Error }
pub fn commit_publication(mut store: HubStore, proposal: sync_protocol.PublishProposal, now_s: i64) -> sync_protocol.PublishReceipt needs { std.sys.Fs, netffi.RawNet }
```

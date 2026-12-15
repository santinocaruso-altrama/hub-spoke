output "group_object_ids" {
  description = "Object ID dei gruppi, da usare nel playbook ansible/playbooks/pa-users.yml."
  value       = { for k, g in azuread_group.this : g.display_name => g.object_id }
}

locals {
  config_file  = yamldecode(file("${path.module}/repositories.yaml"))
  repositories = local.config_file["repositories"]
}

resource "github_repository" "this" {
  for_each = local.repositories

  name               = each.key
  visibility         = try(each.value.repository_options.visibility, "private")
  is_template        = try(each.value.repository_options.is_template, false)
  gitignore_template = try(each.value.repository_options.gitignore_template, null)
  license_template   = try(each.value.repository_options.license_template, null)

  dynamic "template" {
    for_each = try(each.value.repository_options.template, null) != null ? [each.value.repository_options.template] : []
    content {
      owner                = template.value.owner
      repository           = template.value.repository
      include_all_branches = try(template.value.include_all_branches, false)
    }
  }

  # Shared baseline configuration
  allow_auto_merge            = false
  allow_merge_commit          = false
  allow_rebase_merge          = false
  allow_squash_merge          = true
  allow_update_branch         = true
  auto_init                   = true
  delete_branch_on_merge      = true
  has_discussions             = false
  has_downloads               = true
  has_issues                  = true
  has_projects                = true
  has_wiki                    = true
  squash_merge_commit_message = "PR_BODY"
  squash_merge_commit_title   = "PR_TITLE"
  vulnerability_alerts        = true

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [description]
  }
}

resource "github_branch_protection" "main" {
  for_each = local.repositories

  pattern                 = "main"
  repository_id           = github_repository.this[each.key].node_id
  required_linear_history = try(each.value.main_branch_options.require_linear_history, false)
  require_signed_commits  = try(each.value.main_branch_options.require_signed_commits, false)

  # Shared baseline protection
  allows_deletions                = false
  allows_force_pushes             = false
  enforce_admins                  = true
  require_conversation_resolution = true

  required_pull_request_reviews {
    dismiss_stale_reviews           = true
    required_approving_review_count = 1
  }

  required_status_checks {
    strict = true
  }

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [required_status_checks[0].contexts]
  }
}

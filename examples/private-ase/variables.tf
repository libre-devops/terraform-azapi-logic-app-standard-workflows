variable "allow_runner_ip" {
  description = "Let the public IP of whatever runs Terraform reach the package account and the workspace inside the perimeter. Set false for a runner inside the VNet or a peered one, with runner_address_prefixes."
  type        = bool
  default     = true
}

variable "allow_subscription_identities" {
  description = "Let callers with a managed identity from this subscription reach the package account and the workspace inside the perimeter. The runtime storage accounts never get this rule."
  type        = bool
  default     = true
}

variable "ase_mode" {
  description = "internal (the default) builds an internal ASE with no public address. external builds an external ASE for Microsoft Sentinel playbooks, with a public address that admits only the AzureSentinel service tag. Changing it replaces the ASE."
  type        = string
  default     = "internal"

  validation {
    condition     = contains(["internal", "external"], var.ase_mode)
    error_message = "ase_mode must be internal or external."
  }
}

variable "deny_other_outbound" {
  description = "Deny every outbound connection the two NSGs do not allow by name. false leaves Azure's default outbound rules in place, for finding a fault."
  type        = bool
  default     = true
}

variable "deployed_branch" {
  description = "Branch this was deployed from, for the tag module."
  type        = string
  default     = "local"
}

variable "deployed_repo" {
  description = "Repository this was deployed from, for the tag module."
  type        = string
  default     = "terraform-azapi-logic-app-standard-workflows"
}

variable "loc" {
  description = "Short region code used in resource names."
  type        = string
  default     = "uks"
}

variable "monitor_private_link" {
  description = "Build an Azure Monitor private link scope and send rows and telemetry through it. false builds none: the apps reach Azure Monitor's public endpoints with a Microsoft Entra token. Use true only where the network keeps its private DNS to itself."
  type        = bool
  default     = false
}

variable "nsp_access_mode" {
  description = "Access mode of every network security perimeter association. Enforced obeys only the perimeter's rules. Learning logs what the perimeter would deny and falls back to each resource's own firewall, for finding a fault."
  type        = string
  default     = "Enforced"

  validation {
    condition     = contains(["Enforced", "Learning"], var.nsp_access_mode)
    error_message = "nsp_access_mode must be Enforced or Learning."
  }
}

variable "package_sas_type" {
  description = "How the package link is signed. user_delegation uses the Azure CLI on the runner and keeps shared key access off on the package account. service is signed by ARM with the account key, for a runner without the Azure CLI, and turns shared key access on for the package account only."
  type        = string
  default     = "user_delegation"

  validation {
    condition     = contains(["user_delegation", "service"], var.package_sas_type)
    error_message = "package_sas_type must be user_delegation or service."
  }
}

variable "runner_address_prefixes" {
  description = "Address prefixes of a runner inside the VNet or a peered one, allowed to the private endpoint subnet on 443. Use with allow_runner_ip = false. The runner's network also needs the privatelink.blob.core.windows.net zone."
  type        = list(string)
  default     = []
}

variable "scm_ip_restriction_default_action" {
  description = "External mode only: what each app's scm (Kudu) site does with public traffic. Deny closes it, and the ARM ZipDeploy this example uses still works. Set Allow if a deployment of your own needs the scm site."
  type        = string
  default     = "Deny"

  validation {
    condition     = contains(["Allow", "Deny"], var.scm_ip_restriction_default_action)
    error_message = "scm_ip_restriction_default_action must be Allow or Deny."
  }
}

variable "sentinel_api_version" {
  description = "External mode only: the Microsoft.SecurityInsights api-version the playbook uses to read the incident."
  type        = string
  default     = "2025-09-01"
}

variable "short" {
  description = "Short organisation prefix used in resource names."
  type        = string
  default     = "ldo"
}

variable "web_api_version" {
  description = "The Microsoft.Web api-version app 2's workflow uses to ask ARM for the callback URL."
  type        = string
  default     = "2024-04-01"
}

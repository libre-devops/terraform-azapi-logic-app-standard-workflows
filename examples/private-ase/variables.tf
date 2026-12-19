variable "allow_runner_ip" {
  description = "Let the public IP of whatever runs Terraform reach the package account (firewall ip_rules and a network security perimeter inbound rule) and, in internal mode, the workspace (perimeter inbound rule, for the verification queries; in external mode the workspace is outside the perimeter, see ase_mode). Set false for a runner inside the VNet or a peered one: the package account's public endpoint is then off altogether, set allow_subscription_identities = false too to remove the remaining runner rule. The runner reaches the package through its private endpoint (see runner_address_prefixes)."
  type        = bool
  default     = true
}

variable "allow_subscription_identities" {
  description = "Give the runner network security perimeter profile (the package account and, in internal mode, the workspace) an inbound rule for this subscription, which admits callers that authenticate with a managed identity from it. The private profile (runtime storage accounts, Key Vault and the internal DCE) never gets one, so those stay reachable only through private endpoints. Set false to leave the runner profile with only the runner IP rule (allow_runner_ip)."
  type        = bool
  default     = true
}

variable "ase_mode" {
  description = "What the example proves. internal (the default) builds the fully private proof: an internal (ILB) ASE, no public endpoint on any app. external builds option 3: an external ASE whose apps answer on a public address restricted to the AzureSentinel service tag, Microsoft Sentinel onboarded on the workspace, and a Sentinel incident playbook on app 1 run by an automation rule; runtime storage, the package fetch and the DCE stay private. The ASE's load balancing mode is fixed at creation, so changing this replaces the ASE (hours). See the README's mode table."
  type        = string
  default     = "internal"

  validation {
    condition     = contains(["internal", "external"], var.ase_mode)
    error_message = "ase_mode must be internal or external."
  }
}

variable "deny_other_outbound" {
  description = "Deny every outbound connection the two NSGs do not allow by name (DenyAllOutbound at priority 4096 on both subnets). false leaves Azure's default outbound rules in charge, which is the first step when a deployment is built up one control at a time."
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

variable "nsp_access_mode" {
  description = "Access mode of every network security perimeter association. Enforced (the default) obeys only the perimeter's rules; Learning falls back to each resource's own firewall when no perimeter rule matches, for a live run that Enforced blocks unexpectedly. Private endpoint traffic is not subject to the perimeter in either mode."
  type        = string
  default     = "Enforced"

  validation {
    condition     = contains(["Enforced", "Learning"], var.nsp_access_mode)
    error_message = "nsp_access_mode must be Enforced or Learning."
  }
}

variable "package_sas_type" {
  description = "How the package SAS is signed. user_delegation (the default) uses the Azure CLI on the runner and leaves shared key access off on the package account. service is signed by ARM with the account key, for runners without the Azure CLI, and turns shared key access on for the package account only."
  type        = string
  default     = "user_delegation"

  validation {
    condition     = contains(["user_delegation", "service"], var.package_sas_type)
    error_message = "package_sas_type must be user_delegation or service."
  }
}

variable "runner_address_prefixes" {
  description = "Address prefixes of a self-hosted runner inside the VNet or a peered one, allowed through the private endpoint subnet's NSG on 443 to upload the package. Use with allow_runner_ip = false; the runner's network also needs the privatelink.blob.core.windows.net zone."
  type        = list(string)
  default     = []
}

variable "scm_ip_restriction_default_action" {
  description = "External mode only: what each app's scm (Kudu) site does with public traffic no rule matches. Deny (the default) closes the public scm site completely. Microsoft Learn does not say whether the ARM ZipDeploy this example uses reaches Kudu through those access restrictions; if a live run fails the deploy with Deny, set Allow and say so in the run's findings. Internal mode leaves the scm site alone: it is on the internal load balancer."
  type        = string
  default     = "Deny"

  validation {
    condition     = contains(["Allow", "Deny"], var.scm_ip_restriction_default_action)
    error_message = "scm_ip_restriction_default_action must be Allow or Deny."
  }
}

variable "short" {
  description = "Short organisation prefix used in resource names."
  type        = string
  default     = "ldo"
}

variable "web_api_version" {
  description = "Microsoft.Web api-version app 2's workflow uses for the listCallbackUrl call to ARM."
  type        = string
  default     = "2024-04-01"
}

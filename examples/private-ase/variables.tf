variable "allow_runner_ip" {
  description = "Let the public IP of whatever runs Terraform reach the package account (firewall ip_rules and a network security perimeter inbound rule) and the workspace (perimeter inbound rule, for the verification queries). Set false for a runner inside the VNet or a peered one: the package account's public endpoint is then off altogether, the perimeter has no inbound rule, and the runner reaches the package through its private endpoint (see runner_address_prefixes)."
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

variable "runner_address_prefixes" {
  description = "Address prefixes of a self-hosted runner inside the VNet or a peered one, allowed through the private endpoint subnet's NSG on 443 to upload the package. Use with allow_runner_ip = false; the runner's network also needs the privatelink.blob.core.windows.net zone."
  type        = list(string)
  default     = []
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

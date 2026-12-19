<!--
  Header for the minimal example README. Edit this file, then regenerate the section between the
  markers from this folder:
  pwsh -NoProfile -Command "Import-Module LibreDevOpsHelpers -Force; Update-LdoReadmeWithTerraformDocs -CodePath . -ReadmeHeaderFile HEADER.md"
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Minimal example

One Logic App Standard app on its own WS1 plan, one workflow, and a separate package account from
the storage-account module. The environment comes from the Terraform workspace
(`terraform.workspace`), not a variable. Run it with `just e2e minimal`, which applies the stack
then always destroys it. The plan bills for every hour it exists, so do not leave it running.

Whatever runs Terraform needs the Azure CLI signed in as the same identity: the default package SAS
is signed by `az`. The example grants that identity Storage Blob Data Contributor on the package
account and waits 180 seconds for the role to reach the data plane before the upload.

The package account allows public network access, so a hosted runner can write to it. To lock it
down, allow-list the runner's egress IP or use a blob private endpoint with a runner inside the
VNet; see Private networking in the [module README](../../README.md).

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

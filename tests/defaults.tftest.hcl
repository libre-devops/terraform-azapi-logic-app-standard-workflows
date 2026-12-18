# Offline gates. No Azure, no credentials, no cost: the providers are mocked and the only things
# that really run are the zip build and the pure-HCL rendering, which is where the module's
# behaviour actually lives.

# The blob url is left to the mock, so each new blob gets its own, as a real one carries its name.
mock_provider "azurerm" {}

# The package account read returns only its shared key setting, and listServiceSas returns only the
# token: no account key appears anywhere in the module.
mock_provider "azapi" {
  mock_data "azapi_resource" {
    defaults = {
      output = { properties = { allowSharedKeyAccess = true } }
    }
  }

  mock_resource "azapi_resource_action" {
    defaults = {
      sensitive_output = { serviceSasToken = "sv=2025-01-01&sr=b&sp=r&spr=https&sig=mock" }
    }
  }
}

variables {
  logic_app_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Web/sites/logic-ldo-uks-prd-001"

  package_storage = {
    storage_account_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Storage/storageAccounts/stldouksprd001"
    container_name     = "deployments"
  }

  workflows = {
    "incident-ack" = {
      definition = <<-JSON
        {
          "definition": {
            "$schema": "https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#",
            "contentVersion": "1.0.0.0",
            "triggers": { "manual": { "type": "Request", "kind": "Http" } },
            "actions": { "Compose": { "type": "Compose", "inputs": "hello", "runAfter": {} } },
            "outputs": {}
          },
          "kind": "Stateful"
        }
      JSON
    }
  }
}

run "package_is_built_from_the_workflows" {
  command = plan

  assert {
    condition     = contains(output.package_files, "incident-ack/workflow.json")
    error_message = "each workflow must become <name>/workflow.json in the package"
  }

  assert {
    condition     = contains(output.package_files, "host.json") && contains(output.package_files, "connections.json")
    error_message = "the package must carry host.json and connections.json alongside the workflows"
  }

  assert {
    condition     = output.workflow_names == tolist(["incident-ack"])
    error_message = "workflow_names must list the deployed workflows"
  }
}

run "a_bare_definition_is_wrapped" {
  command = plan

  variables {
    workflows = {
      "bare" = {
        definition = <<-JSON
          {
            "$schema": "https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#",
            "contentVersion": "1.0.0.0",
            "triggers": { "Recurrence": { "type": "Recurrence", "recurrence": { "frequency": "Day", "interval": 1 } } },
            "actions": {},
            "outputs": {}
          }
        JSON
      }
    }
  }

  assert {
    condition     = contains(output.package_files, "bare/workflow.json")
    error_message = "a bare definition must still produce a workflow.json"
  }
}

run "an_empty_workflow_map_is_rejected" {
  command = plan

  variables {
    workflows = {}
  }

  expect_failures = [var.workflows]
}

run "a_definition_without_a_trigger_is_rejected" {
  command = plan

  variables {
    workflows = {
      "no-trigger" = {
        definition = "{\"$schema\":\"x\",\"contentVersion\":\"1.0.0.0\",\"triggers\":{},\"actions\":{}}"
      }
    }
  }

  expect_failures = [var.workflows]
}

run "a_non_json_definition_is_rejected" {
  command = plan

  variables {
    workflows = {
      "broken" = { definition = "not json at all" }
    }
  }

  expect_failures = [var.workflows]
}

# A Consumption code-view export: the $connections declaration plus the expression that reads it.
run "a_consumption_connector_export_is_rejected" {
  command = plan

  variables {
    workflows = {
      "from-consumption" = {
        definition = <<-JSON
          {
            "$schema": "https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#",
            "contentVersion": "1.0.0.0",
            "parameters": { "$connections": { "defaultValue": {}, "type": "Object" } },
            "triggers": { "manual": { "type": "Request", "kind": "Http" } },
            "actions": {
              "Send_email": {
                "type": "ApiConnection",
                "inputs": { "host": { "connection": { "name": "@parameters('$connections')['office365']['connectionId']" } }, "method": "post", "path": "/v2/Mail" },
                "runAfter": {}
              }
            },
            "outputs": {}
          }
        JSON
      }
    }
  }

  expect_failures = [var.workflows]
}

# The expression alone, inside a wrapped Standard workflow.json, is caught too.
run "a_consumption_connection_expression_is_rejected" {
  command = plan

  variables {
    workflows = {
      "half-converted" = {
        definition = <<-JSON
          {
            "definition": {
              "$schema": "https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#",
              "contentVersion": "1.0.0.0",
              "triggers": { "manual": { "type": "Request", "kind": "Http" } },
              "actions": {
                "Send_email": {
                  "type": "ApiConnection",
                  "inputs": { "host": { "connection": { "name": "@parameters('$connections')['office365']['connectionId']" } }, "method": "post", "path": "/v2/Mail" },
                  "runAfter": {}
                }
              },
              "outputs": {}
            },
            "kind": "Stateful"
          }
        JSON
      }
    }
  }

  expect_failures = [var.workflows]
}

# The bare word in ordinary text is not a connector reference and must not trip the guard.
run "the_word_connections_in_text_is_allowed" {
  command = plan

  variables {
    workflows = {
      "mentions-it" = {
        definition = <<-JSON
          {
            "$schema": "https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#",
            "contentVersion": "1.0.0.0",
            "triggers": { "manual": { "type": "Request", "kind": "Http" } },
            "actions": { "Compose": { "type": "Compose", "inputs": "Consumption used $connections; Standard does not.", "runAfter": {} } },
            "outputs": {}
          }
        JSON
      }
    }
  }

  assert {
    condition     = length(local.decoded) == 1
    error_message = "a workflow that only mentions $connections in text must plan"
  }
}

run "a_bad_logic_app_id_is_rejected" {
  command = plan

  variables {
    logic_app_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Logic/workflows/not-a-site"
  }

  expect_failures = [var.logic_app_id]
}

run "managed_identity_auth_is_written_in_the_azure_format" {
  command = plan

  variables {
    # The workflow must reference the connection, or the connections_are_referenced check fires,
    # which is itself the behaviour asserted by the run below this one.
    workflows = {
      "uses-sentinel" = {
        definition = <<-JSON
          {
            "$schema": "https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#",
            "contentVersion": "1.0.0.0",
            "triggers": { "manual": { "type": "Request", "kind": "Http" } },
            "actions": {
              "Add_comment": {
                "type": "ApiConnection",
                "inputs": { "host": { "connection": { "referenceName": "azuresentinel" } }, "method": "post", "path": "/Incidents/Comment" },
                "runAfter": {}
              }
            },
            "outputs": {}
          }
        JSON
      }
    }

    managed_api_connections = {
      "azuresentinel" = {
        connection_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Web/connections/conn-sentinel"
        managed_api_id         = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Web/locations/uksouth/managedApis/azuresentinel"
        connection_runtime_url = "https://uksouth.common.logic-uksouth.azure-apihub.net/apim/azuresentinel/abc/"
      }
    }
  }

  assert {
    condition     = strcontains(local.connections_json, "ManagedServiceIdentity")
    error_message = "connections.json must use the Azure authentication format, not the Visual Studio Code Raw/Key shape"
  }
}

# The SAS comes from listServiceSas on the package account: blob scoped, read only, https only,
# with its window pinned to the package version. Nothing in state carries an account key.
run "sas_is_minted_by_list_service_sas" {
  command = apply

  assert {
    condition = (
      azapi_resource_action.package_sas[0].action == "ListServiceSas" &&
      azapi_resource_action.package_sas[0].method == "POST" &&
      azapi_resource_action.package_sas[0].resource_id == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Storage/storageAccounts/stldouksprd001" &&
      startswith(azapi_resource_action.package_sas[0].type, "Microsoft.Storage/storageAccounts@")
    )
    error_message = "The SAS should come from the ListServiceSas action on the package storage account."
  }

  assert {
    condition = (
      azapi_resource_action.package_sas[0].body.canonicalizedResource == "/blob/stldouksprd001/deployments/${azurerm_storage_blob.package[0].name}" &&
      azapi_resource_action.package_sas[0].body.signedResource == "b" &&
      azapi_resource_action.package_sas[0].body.signedPermission == "r" &&
      azapi_resource_action.package_sas[0].body.signedProtocol == "https"
    )
    error_message = "The SAS should be read only, https only, and scoped to the package blob."
  }

  assert {
    condition = (
      azapi_resource_action.package_sas[0].body.signedStart == time_static.sas[0].rfc3339 &&
      azapi_resource_action.package_sas[0].body.signedExpiry == timeadd(time_static.sas[0].rfc3339, "2h")
    )
    error_message = "The SAS window should be pinned to the package version, two hours by default."
  }

  assert {
    condition     = local.package_uri == "${azurerm_storage_blob.package[0].url}?sv=2025-01-01&sr=b&sp=r&spr=https&sig=mock"
    error_message = "The packageUri should be the blob URL plus the minted token."
  }

  assert {
    condition     = azapi_resource_action.deploy.body.properties.packageUri == local.package_uri && terraform_data.package_version.output == local.package_uri
    error_message = "The deployment and its replace trigger should carry the packageUri."
  }
}

# Planned again with nothing changed: the action keeps its body and its token, so the packageUri is
# known and identical, which means no new SAS, no deploy body change and no replace trigger.
run "an_unchanged_package_plans_no_change" {
  command = plan

  assert {
    condition = (
      output.package_sha256 == run.sas_is_minted_by_list_service_sas.package_sha256 &&
      output.package_blob_name == run.sas_is_minted_by_list_service_sas.package_blob_name &&
      local.package_uri == run.sas_is_minted_by_list_service_sas.package_uri
    )
    error_message = "An unchanged package should plan the same blob, the same SAS and the same packageUri."
  }
}

# A content change is a new blob name and a new SAS body. Against Azure the new name forces a new
# blob (and so a new url), and azapi marks the action's output unknown whenever its body changes, so
# the token is minted again and the packageUri and its replace trigger change with it. The mock
# updates in place and keeps both, so this run checks the parts the module owns: the new package
# lands under a new name, the SAS is asked for that blob, and the deploy and trigger still read the
# composed packageUri.
run "a_content_change_redeploys" {
  command = apply

  variables {
    workflows = {
      "incident-ack" = {
        definition = <<-JSON
          {
            "definition": {
              "$schema": "https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#",
              "contentVersion": "1.0.0.0",
              "triggers": { "manual": { "type": "Request", "kind": "Http" } },
              "actions": { "Compose": { "type": "Compose", "inputs": "hello again", "runAfter": {} } },
              "outputs": {}
            },
            "kind": "Stateful"
          }
        JSON
      }
    }
  }

  assert {
    condition = (
      output.package_sha256 != run.sas_is_minted_by_list_service_sas.package_sha256 &&
      output.package_blob_name != run.sas_is_minted_by_list_service_sas.package_blob_name &&
      azurerm_storage_blob.package[0].name == output.package_blob_name
    )
    error_message = "A content change should be uploaded as a new blob."
  }

  assert {
    condition = (
      azapi_resource_action.package_sas[0].body.canonicalizedResource == "/blob/stldouksprd001/deployments/${output.package_blob_name}" &&
      azapi_resource_action.package_sas[0].body.signedStart == time_static.sas[0].rfc3339
    )
    error_message = "A content change should change the SAS request to the new blob, so a new SAS is minted."
  }

  assert {
    condition = (
      terraform_data.package_version.output == local.package_uri &&
      azapi_resource_action.deploy.body.properties.packageUri == local.package_uri
    )
    error_message = "The deployment and its replace trigger should carry the packageUri built from the new blob."
  }
}

# A package account with shared key access off can never honour the service SAS.
run "a_package_account_without_shared_keys_is_rejected" {
  command = plan

  override_data {
    target = data.azapi_resource.package_account[0]
    values = {
      output = { properties = { allowSharedKeyAccess = false } }
    }
  }

  expect_failures = [azapi_resource_action.package_sas]
}

# A package_uri staged by the caller builds nothing and reads no storage.
run "a_staged_package_uri_mints_nothing" {
  command = plan

  variables {
    package_storage = null
    package_uri     = "https://packages.example.com/logic-app-standard.zip"
  }

  assert {
    condition = (
      length(azapi_resource_action.package_sas) == 0 &&
      length(data.azapi_resource.package_account) == 0 &&
      azapi_resource_action.deploy.body.properties.packageUri == "https://packages.example.com/logic-app-standard.zip"
    )
    error_message = "A staged package_uri should be deployed as given, with no SAS and no storage read."
  }
}

run "enhanced_telemetry_is_off_by_default" {
  command = plan

  assert {
    condition     = !can(jsondecode(local.default_host_json).extensions)
    error_message = "The default host.json should carry no workflow telemetry setting."
  }
}

run "enhanced_telemetry_sets_the_v2_runtime_setting" {
  command = plan

  variables {
    app_insights_enhanced_telemetry = true
  }

  assert {
    condition = (
      jsondecode(local.package_files["host.json"]).extensions.workflow.Settings["Runtime.ApplicationInsightTelemetryVersion"] == "v2" &&
      jsondecode(local.package_files["host.json"]).extensionBundle.id == "Microsoft.Azure.Functions.ExtensionBundle.Workflows"
    )
    error_message = "The flag should add the v2 telemetry setting to the default host.json and keep the bundle."
  }
}

run "enhanced_telemetry_with_own_host_json_is_rejected" {
  command = plan

  variables {
    app_insights_enhanced_telemetry = true
    host_json                       = "{\"version\": \"2.0\"}"
  }

  expect_failures = [var.app_insights_enhanced_telemetry]
}

# A connection set the 5.0 way writes exactly the 5.0 entry: no identity, no connectionProperties.
run "a_connection_without_the_new_fields_is_unchanged" {
  command = plan

  # Only connections.json is under test here, so no workflow references the connection.
  expect_failures = [check.connections_are_referenced]

  variables {
    managed_api_connections = {
      "azuresentinel" = {
        connection_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Web/connections/conn-sentinel"
        managed_api_id         = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Web/locations/uksouth/managedApis/azuresentinel"
        connection_runtime_url = "https://uksouth.common.logic-uksouth.azure-apihub.net/apim/azuresentinel/abc/"
      }
    }
  }

  assert {
    condition = jsondecode(local.connections_json).managedApiConnections.azuresentinel == {
      api                  = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Web/locations/uksouth/managedApis/azuresentinel" }
      connection           = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Web/connections/conn-sentinel" }
      connectionRuntimeUrl = "https://uksouth.common.logic-uksouth.azure-apihub.net/apim/azuresentinel/abc/"
      authentication       = { type = "ManagedServiceIdentity" }
    }
    error_message = "A connection without identity_id or target_audience must write the same entry as 5.0."
  }
}

# Microsoft's connections.json has two authentication blocks: the token store one, and
# connectionProperties for the target. Each takes an optional user-assigned identity.
run "target_authentication_is_written_when_an_audience_is_set" {
  command = plan

  # Only connections.json is under test here, so no workflow references the connection.
  expect_failures = [check.connections_are_referenced]

  variables {
    managed_api_connections = {
      "keyvault" = {
        connection_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Web/connections/conn-keyvault"
        managed_api_id         = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Web/locations/uksouth/managedApis/keyvault"
        connection_runtime_url = "https://uksouth.common.logic-uksouth.azure-apihub.net/apim/keyvault/abc/"
        identity_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/uami-logic"
        target_audience        = "https://vault.azure.net"
        target_identity_id     = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/uami-logic"
      }
    }
  }

  assert {
    condition = jsondecode(local.connections_json).managedApiConnections.keyvault.authentication == {
      type     = "ManagedServiceIdentity"
      identity = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/uami-logic"
    }
    error_message = "identity_id should name the identity on the token store authentication block."
  }

  assert {
    condition = jsondecode(local.connections_json).managedApiConnections.keyvault.connectionProperties == {
      authentication = {
        type     = "ManagedServiceIdentity"
        audience = "https://vault.azure.net"
        identity = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/uami-logic"
      }
    }
    error_message = "target_audience and target_identity_id should write connectionProperties.authentication."
  }
}

# With only an audience, the target block carries no identity, so the system-assigned one is used.
run "an_audience_alone_uses_the_system_assigned_identity" {
  command = plan

  # Only connections.json is under test here, so no workflow references the connection.
  expect_failures = [check.connections_are_referenced]

  variables {
    managed_api_connections = {
      "keyvault" = {
        connection_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Web/connections/conn-keyvault"
        managed_api_id         = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Web/locations/uksouth/managedApis/keyvault"
        connection_runtime_url = "https://uksouth.common.logic-uksouth.azure-apihub.net/apim/keyvault/abc/"
        target_audience        = "https://vault.azure.net"
      }
    }
  }

  assert {
    condition = (
      jsondecode(local.connections_json).managedApiConnections.keyvault.authentication == { type = "ManagedServiceIdentity" } &&
      jsondecode(local.connections_json).managedApiConnections.keyvault.connectionProperties == { authentication = { type = "ManagedServiceIdentity", audience = "https://vault.azure.net" } }
    )
    error_message = "Without identity ids both blocks should carry no identity property."
  }
}

run "an_identity_id_that_is_not_a_user_assigned_identity_is_rejected" {
  command = plan

  variables {
    managed_api_connections = {
      "keyvault" = {
        connection_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Web/connections/conn-keyvault"
        managed_api_id         = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Web/locations/uksouth/managedApis/keyvault"
        connection_runtime_url = "https://uksouth.common.logic-uksouth.azure-apihub.net/apim/keyvault/abc/"
        identity_id            = "00000000-0000-0000-0000-000000000000"
      }
    }
  }

  expect_failures = [var.managed_api_connections]
}

run "an_identity_id_with_key_authentication_is_rejected" {
  command = plan

  variables {
    managed_api_connections = {
      "keyvault" = {
        connection_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Web/connections/conn-keyvault"
        managed_api_id         = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Web/locations/uksouth/managedApis/keyvault"
        connection_runtime_url = "https://uksouth.common.logic-uksouth.azure-apihub.net/apim/keyvault/abc/"
        managed_identity_auth  = false
        identity_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/uami-logic"
      }
    }
  }

  expect_failures = [var.managed_api_connections]
}

run "a_target_audience_that_is_not_https_is_rejected" {
  command = plan

  variables {
    managed_api_connections = {
      "keyvault" = {
        connection_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Web/connections/conn-keyvault"
        managed_api_id         = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Web/locations/uksouth/managedApis/keyvault"
        connection_runtime_url = "https://uksouth.common.logic-uksouth.azure-apihub.net/apim/keyvault/abc/"
        target_audience        = "vault.azure.net"
      }
    }
  }

  expect_failures = [var.managed_api_connections]
}

run "a_target_identity_without_an_audience_is_rejected" {
  command = plan

  variables {
    managed_api_connections = {
      "keyvault" = {
        connection_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Web/connections/conn-keyvault"
        managed_api_id         = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Web/locations/uksouth/managedApis/keyvault"
        connection_runtime_url = "https://uksouth.common.logic-uksouth.azure-apihub.net/apim/keyvault/abc/"
        target_identity_id     = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/uami-logic"
      }
    }
  }

  expect_failures = [var.managed_api_connections]
}

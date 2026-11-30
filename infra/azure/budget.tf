# A cost alarm on the environment's resource group: Azure mails the owners and contributors of the group
# when the month's cost is forecast to pass the budget, and again when it does. Only made when
# monthly_budget is above 0. It warns, it does not stop anything.
# The month the budget starts in, written down when it is first made and kept from then on: a start date
# that moved with every run would make Azure replace the budget.
resource "time_static" "budget" {
  count = var.monthly_budget > 0 ? 1 : 0
}

resource "azurerm_consumption_budget_resource_group" "this" {
  count = var.monthly_budget > 0 ? 1 : 0

  name              = "budget-${local.base}"
  resource_group_id = data.azurerm_resource_group.this.id
  amount            = var.monthly_budget
  time_grain        = "Monthly"

  time_period {
    # Must be the first day of a month, and for a monthly budget not before the current month.
    start_date = var.budget_start_date != "" ? var.budget_start_date : formatdate("YYYY-MM-01'T'00:00:00'Z'", time_static.budget[0].rfc3339)
  }

  notification {
    enabled        = true
    threshold      = 80
    threshold_type = "Forecasted"
    operator       = "GreaterThan"
    contact_roles  = ["Owner", "Contributor"]
  }

  notification {
    enabled       = true
    threshold     = 100
    operator      = "GreaterThan"
    contact_roles = ["Owner", "Contributor"]
  }
}

param location string
param workspaceId string
param operatorEmail string

var panels = [
  {
    name: 'Intake failures'
    query: loadTextContent('../monitoring/failures.kql')
    measure: 'Events'
    threshold: 5
  }
  {
    name: 'Intake latency'
    query: loadTextContent('../monitoring/latency.kql')
    measure: 'P95Ms'
    threshold: 2000
  }
  {
    name: 'Duplicate storm'
    query: loadTextContent('../monitoring/duplicates.kql')
    measure: 'Duplicates'
    threshold: 15
  }
  {
    name: 'Dead-letter growth'
    query: loadTextContent('../monitoring/dead-letter-growth.kql')
    measure: 'Growth'
    threshold: 5
  }
]

resource notification 'Microsoft.Insights/actionGroups@2023-01-01' = {
  name: 'exchange-operators'
  location: 'global'
  properties: {
    groupShortName: 'exchange'
    enabled: true
    emailReceivers: [
      { name: 'Exchange operator', emailAddress: operatorEmail, useCommonAlertSchema: true }
    ]
  }
}

resource alerts 'Microsoft.Insights/scheduledQueryRules@2023-12-01' = [for panel in panels: {
  name: 'exchange-${replace(toLower(panel.name), ' ', '-')}'
  location: location
  kind: 'LogAlert'
  properties: {
    displayName: panel.name
    severity: 2
    enabled: true
    evaluationFrequency: 'PT5M'
    windowSize: 'PT15M'
    scopes: [workspaceId]
    criteria: {
      allOf: [
        {
          query: panel.query
          metricMeasureColumn: panel.measure
          timeAggregation: 'Maximum'
          operator: 'GreaterThanOrEqual'
          threshold: panel.threshold
          failingPeriods: { numberOfEvaluationPeriods: 1, minFailingPeriodsToAlert: 1 }
        }
      ]
    }
    autoMitigate: true
    skipQueryValidation: true
    actions: { actionGroups: [notification.id] }
  }
}]

var workbookItems = [for panel in panels: {
  type: 3
  name: panel.name
  content: {
    version: 'KqlItem/1.0'
    title: panel.name
    query: panel.query
    size: 0
    queryType: 0
    resourceType: 'microsoft.operationalinsights/workspaces'
    crossComponentResources: [workspaceId]
    visualization: 'table'
  }
}]


resource workbook 'Microsoft.Insights/workbooks@2023-06-01' = {
  name: guid(resourceGroup().id, 'exchange-workbook')
  location: location
  kind: 'shared'
  properties: {
    displayName: 'Disease report exchange'
    sourceId: workspaceId
    category: 'workbook'
    serializedData: string({
      version: 'Notebook/1.0'
      items: workbookItems
      fallbackResourceIds: [workspaceId]
    })
  }
}

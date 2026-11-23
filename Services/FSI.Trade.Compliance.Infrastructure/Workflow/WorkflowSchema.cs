namespace FSI.Trade.Compliance.Infrastructure.Workflow;

/// <summary>
/// Single source of truth for the SQL Server schema that holds every
/// OptimaJet workflow-engine object (Workflow* tables + spWorkflow* procs).
///
/// Used by:
///  - <see cref="WorkflowRuntimeFactory"/> — passed to both MSSQLProvider
///    instances (v3.5.0 ctor: <c>MSSQLProvider(connectionString, schema)</c>,
///    verified against OptimaJet.Workflow.MSSQL.dll metadata);
///  - the four EF configurations under Persistence/Configurations/Workflow.
///
/// DEPLOYMENT ORDER: run database/migrations/2026_11_068_MoveWorkflowEngineToWorkflowSchema.sql
/// BEFORE deploying a build that carries this value as "workflow". The script
/// transfers all Workflow%/spWorkflow% objects out of dbo and re-points
/// dbo.TmX_Transaction_VW at workflow.WorkflowInbox.
/// </summary>
public static class WorkflowSchema
{
    public const string Name = "workflow";
}

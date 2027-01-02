// expected by test-diff-sweep.selftest.ps1, the line numbers matter
public class IncompleteReasonFixture
{
	// YDB and ClickHouse have no UPDATE over a join
	[Test]
	public void OnlyExcludedNamed([IncludeDataSources(true, TestProvName.AllSQLite, TestProvName.AllSqlServer)] string context) { }

	// only SQL Server can update a CTE
	[Test]
	public void IncludedNamed([IncludeDataSources(true, TestProvName.AllSqlServer2008Plus)] string context) { }

	// SQLite, SQL Server and others can run it
	[Test]
	public void OthersUnnamed([IncludeDataSources(true, TestProvName.AllSQLite, TestProvName.AllSqlServer)] string context) { }

	// the refusal is made while the query is built, one database is enough
	[Test]
	public void NoDatabaseNamed([IncludeDataSources(true, TestProvName.AllSQLite)] string context) { }

	// YDB and ClickHouse have no UPDATE over a join
	[Test]
	public void Exclusion([DataSources(TestProvName.AllYdb, TestProvName.AllClickHouse)] string context) { }

	// YDB and some others refuse it
	[Test]
	public void ExclusionUnnamed([DataSources(TestProvName.AllYdb)] string context) { }

	sealed record PositionalRecordWithIdentity(
		[property: PrimaryKey, Identity] int     Id,
		[property: Column]               string? Name);

	[Table("ShortName")]
	sealed record PositionalRecordWithShortTable(
		[property: PrimaryKey, Identity] int Id);

	sealed record PositionalRecordWithoutIdentity(
		[property: PrimaryKey] int     Id,
		[property: Column]     string? Name);

	sealed class AfterTheRecords
	{
		[PrimaryKey, Identity] public int Id { get; set; }
	}

	// refused while the query is built, the same way for Oracle and the rest
	[Test]
	public void TheRestCovered([IncludeDataSources(true, TestProvName.AllSQLite)] string context) { }
}

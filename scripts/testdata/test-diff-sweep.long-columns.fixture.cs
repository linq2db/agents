using LinqToDB.Mapping;

namespace Tests
{
	public class LongColumnFixture
	{
		[Table]
		sealed class PlainLong
		{
			[PrimaryKey] public int   Id    { get; set; }
			[Column]     public long? Value { get; set; }
		}

		[Table]
		sealed class ExcludedLong
		{
			[PrimaryKey] public int  Id    { get; set; }
			[Column]     public long Value { get; set; }
		}

		[Table]
		sealed class WrappedExclusionLong
		{
			[PrimaryKey] public int   Id    { get; set; }
			[Column]     public ulong Value { get; set; }
		}

		[Table]
		sealed class OtherDatabaseType
		{
			[PrimaryKey]                         public int  Id     { get; set; }
			[Column(DataType = DataType.Money)]  public long Value  { get; set; }
			[NotColumn]                          public long Unused { get; set; }
		}

		[Table]
		sealed class IncludedLong
		{
			[PrimaryKey]                         public int  Id    { get; set; }
			[Column(DataType = DataType.Int64)]  public long Value { get; set; }
		}

		[Table]
		sealed class InlineRowsLong
		{
			[PrimaryKey] public int  Id    { get; set; }
			[Column]     public long Value { get; set; }
		}

		[Test]
		public void Plain([DataSources] string context)
		{
			using var tb = db.CreateLocalTable<PlainLong>();
		}

		[Test]
		public void Excluded([DataSources(TestProvName.AllAccess)] string context)
		{
			using var tb = db.CreateLocalTable<ExcludedLong>();
		}

		[Test]
		public void WrappedExclusion(
			[DataSources(
				TestProvName.AllSybase,
				TestProvName.AllAccess)] string context)
		{
			using var tb = db.CreateLocalTable<WrappedExclusionLong>();
		}

		[Test]
		public void OtherType([DataSources] string context)
		{
			using var tb = db.CreateLocalTable<OtherDatabaseType>();
		}

		[Test]
		public void Included([IncludeDataSources(TestProvName.AllAccess)] string context)
		{
			using var tb = db.CreateLocalTable<IncludedLong>();
		}

		[Test]
		public void InlineRows([DataSources] string context)
		{
			using var tb = db.CreateLocalTable(
			[
				new InlineRowsLong { Id = 1 },
			]);
		}
	}
}

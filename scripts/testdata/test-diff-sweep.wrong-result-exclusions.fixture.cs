namespace Tests
{
	public class WrongResultFixture : TestBase
	{
		// Sybase cannot run it, see #1234.
		[Test]
		public void CitesAnIssue([DataSources(TestProvName.AllSybase)] string context)
		{
		}

		// SQL CE and Sybase lose the order.
		[Test] public void LosesTheOrder([DataSources(ProviderName.SqlCe, TestProvName.AllSybase)] string context) { }

		// Access returns the wrong rows.
		[Test(Description = "described")]
		[Category("X")]
		public void ReturnsWrongRows([DataSources(TestProvName.AllAccess)] string context)
		{
		}

		// Access rejects a FROM-less SELECT.
		[Test]
		public void Refusal([DataSources(TestProvName.AllAccess)] string context)
		{
		}

		/// <summary>Access would answer with a wrong value.</summary>
		[Test]
		public void OnlyInTheDoc([DataSources(TestProvName.AllAccess)] string context)
		{
		}

		// Only SQLite keeps what the others drop.
		[Test]
		public void Whitelist([IncludeDataSources(TestProvName.AllSQLite)] string context)
		{
		}
	}
}

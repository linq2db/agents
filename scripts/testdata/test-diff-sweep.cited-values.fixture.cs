namespace Tests
{
	public class CitedValuesFixture
	{
		// Beta is left out, it fails: linq2db#1234
		[Test(Description = "x")]
		public void MultiLineSignature(
			[DataSources] string context,
			[Values(Mode.Alpha, Mode.Gamma)] Mode mode)
		{
		}

		// see https://github.com/linq2db/linq2db/issues/1234
		[Test]
		public void OneLineSignature([DataSources] string context, [Values(Sql.Mode.Alpha)] Sql.Mode mode)
		{
		}

		// Beta makes no difference here
		[Test]
		public void ReasonWithoutIssue([Values(Mode.Alpha)] Mode mode)
		{
		}

		[Test(Description = "https://github.com/linq2db/linq2db/issues/1234")]
		public void IssueOnlyInDescription([Values(Mode.Alpha)] Mode mode)
		{
		}

		// https://github.com/linq2db/linq2db/issues/1234 - the issue this test covers
		[Test]
		public void CommentOpensWithUrl([Values(Mode.Alpha)] Mode mode)
		{
		}

		// linq2db#1234
		[Test]
		public void AllValues([Values] Mode mode)
		{
		}

		// linq2db#1234
		[Test]
		public void NotAnEnum([Values(1, 2)] int value)
		{
		}
	}
}

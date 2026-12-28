using LinqToDB.Mapping;

namespace Tests
{
	public class AnyExceptionFixture
	{
		[Table]
		sealed class IdentityNameOf21Chars
		{
			[PrimaryKey, Identity] public int Id { get; set; }
		}

		[Table("Short")]
		sealed class LongClassNameWithShortTable
		{
			[PrimaryKey, Identity] public int Id { get; set; }
		}

		[Table(Name = "TableNameThatIsTooLong")]
		sealed class ShortClass
		{
			//[SequenceName("x")]
			[PrimaryKey]           public int Id    { get; set; }
			[SequenceName("Seq")]  public int Value { get; set; }
		}

		[Table]
		sealed class LongNameWithoutIdentityColumn
		{
			//[SequenceName("x")]
			[PrimaryKey] public int Id { get; set; }
		}

		public void Test()
		{
			Assert.That(Run, Throws.Exception);
			Assert.That(Run, Throws.Exception.With.Message.Contains("x"));
			Assert.That(Run, Throws.Exception
				.With.Message.Contains("x"));
			Assert.That(
				Run,
				Throws.Exception
			);
			// Throws.Exception
			Assert.That(Run, Throws.TypeOf<System.Exception>());
		}
	}
}

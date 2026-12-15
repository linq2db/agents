using System;

namespace Sample
{
	public class RawStringFixture
	{
		void Real()
		{
			var a = Items().Where(x => x).ToList();
			// real chain above (line 9); the same text in a raw string below is data
			var expected = """
				var t = Items().Where(x => x).ToList();
				t.AsSqlServer().WithNoLock().Run();
				""";
			var interp = $"""
				{x} Items().Where(y => y).ToList();
				""";
			var interp2 = $$""""
				text with """ inside: Items().Where(y => y).ToList();
				"""";
			var single = """one line""";
			// a quote in a char literal, a comment and ordinary / verbatim strings opens nothing: """
			var c = '"';
			var s = "";
			var v = @"a """" b";
			var after = Items().Select(x => x).ToArray();
		}
	}
}

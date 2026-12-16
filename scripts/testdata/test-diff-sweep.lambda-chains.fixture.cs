namespace Tests
{
	public class LambdaChainFixture
	{
		public void T()
		{
			using var db = GetDataContext(context, o => o.UseA(1).UseB(2));
			var w = Sql.Window.DefineWindow(w => w.PartitionBy(x).OrderBy(y));
			var q = db.Parent.Select(p => p.Name.Trim().ToUpper());
			var x = new X(new DataOptions().UseConfiguration(c));
			Assert.That(() => db.Parent.Where(p => p.Id == 1).ToList(), Throws.Exception);
		}
	}
}

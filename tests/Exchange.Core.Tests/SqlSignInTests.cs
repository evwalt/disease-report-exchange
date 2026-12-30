using Microsoft.Data.SqlClient;
using Xunit;

namespace Exchange.Core.Tests;

public sealed class SqlSignInTests
{
    // The Azure deployment signs in to SQL with these methods. SqlClient 7 moved them to a separate package.
    [Theory]
    [InlineData(SqlAuthenticationMethod.ActiveDirectoryManagedIdentity)]
    [InlineData(SqlAuthenticationMethod.ActiveDirectoryDefault)]
    public void Entra_sign_in_is_available(SqlAuthenticationMethod method) =>
        Assert.NotNull(SqlAuthenticationProvider.GetProvider(method));
}

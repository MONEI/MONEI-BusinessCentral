namespace MONEI.Payments.Tests;

using Microsoft.Bank.BankAccount;
using Microsoft.Foundation.NoSeries;
using MONEI.Payments;
using System.TestLibraries.Utilities;

codeunit 70500900 "MONEI Setup Tests"
{
    Subtype = Test;
    TestPermissions = Disabled;

    var
        Assert: Codeunit "Library Assert";
        TestKeyTok: Label 'pk_test_0123456789abcdef0123456789abcdef', Locked = true;

    [Test]
    procedure EnableWithoutKeyFails()
    var
        MONEISetup: Record "MONEI Setup";
    begin
        // Bug: links are attempted with no credentials.
        ResetSetup(MONEISetup);
        SetReadyToEnable(MONEISetup);
        MONEISetup.ClearAPIKey();

        asserterror MONEISetup.Validate(Enabled, true);

        Assert.ExpectedError('Set the MONEI API key before you enable MONEI.');
    end;

    [Test]
    procedure UnknownKeyPrefixIsRefusedAndLiveKeySetsLiveMode()
    var
        MONEISetup: Record "MONEI Setup";
    begin
        // Bug: the mode derivation falls back to test, and live rows are never polled.
        ResetSetup(MONEISetup);

        MONEISetup.SetAPIKey('  mk_live_0123456789abcdef  ');

        MONEISetup.Get();
        Assert.IsTrue(MONEISetup."Key Live Mode", 'An mk_live_ key must set Key Live Mode.');
        Assert.IsTrue(MONEISetup.HasAPIKey(), 'The live key must be stored.');

        // asserterror rolls back the transaction, so it comes last.
        asserterror MONEISetup.SetAPIKey('sk_live_0123456789abcdef');

        Assert.ExpectedError('The API key is not valid.');
    end;

    [Test]
    procedure EnableWithoutPaymentNosFails()
    var
        MONEISetup: Record "MONEI Setup";
    begin
        // Bug: receipt posting fails on every sync.
        ResetSetup(MONEISetup);
        SetReadyToEnable(MONEISetup);
        MONEISetup."Payment Nos." := '';
        MONEISetup.Modify();

        asserterror MONEISetup.Validate(Enabled, true);

        Assert.ExpectedError('Select the payment number series before you enable MONEI.');
    end;

    [Test]
    procedure EnableWithMissingBankAccountFails()
    var
        MONEISetup: Record "MONEI Setup";
    begin
        // Bug: MONEI is enabled with a clearing bank account that does not exist, and every receipt fails at posting.
        ResetSetup(MONEISetup);
        SetReadyToEnable(MONEISetup);
        MONEISetup."Clearing Account No." := 'MONEINONE';
        MONEISetup.Modify();

        asserterror MONEISetup.Validate(Enabled, true);

        Assert.ExpectedError('Select a clearing account that exists before you enable MONEI.');
    end;

    [Test]
    procedure EnableWithBlankGLAccountFails()
    var
        MONEISetup: Record "MONEI Setup";
    begin
        // Bug: MONEI is enabled with no clearing G/L account, and every receipt fails at posting.
        ResetSetup(MONEISetup);
        SetReadyToEnable(MONEISetup);
        MONEISetup.Validate("Clearing Account Type", MONEISetup."Clearing Account Type"::"G/L Account");
        MONEISetup.Modify();

        asserterror MONEISetup.Validate(Enabled, true);

        Assert.ExpectedError('Select a clearing account that exists before you enable MONEI.');
    end;

    [Test]
    procedure KeyIsNotStoredInAnyTableField()
    var
        MONEISetup: Record "MONEI Setup";
        SetupRecordRef: RecordRef;
        SetupFieldRef: FieldRef;
        FieldIndex: Integer;
    begin
        // Bug: the key is exported with the company data.
        ResetSetup(MONEISetup);

        MONEISetup.SetAPIKey(TestKeyTok);

        Assert.IsTrue(MONEISetup.HasAPIKey(), 'The key must be stored in isolated storage.');
        MONEISetup.Get();
        SetupRecordRef.GetTable(MONEISetup);
        for FieldIndex := 1 to SetupRecordRef.FieldCount() do begin
            SetupFieldRef := SetupRecordRef.FieldIndex(FieldIndex);
            Assert.AreEqual(0, StrPos(Format(SetupFieldRef.Value()), TestKeyTok), StrSubstNo('Field %1 holds the API key.', SetupFieldRef.Name()));
        end;
    end;

    [Test]
    procedure EnvironmentCopyCleanupDisablesAndDeletesKey()
    var
        MONEISetup: Record "MONEI Setup";
    begin
        // Bug: a sandbox copy of production cancels and creates live MONEI payments.
        // The Environment Cleanup event is internal to the System Application, so the test calls
        // the procedure that the OnClearCompanyConfig subscriber runs.
        ResetSetup(MONEISetup);
        SetReadyToEnable(MONEISetup);
        MONEISetup.Validate(Enabled, true);
        MONEISetup.Modify();

        MONEISetup.ClearForEnvironmentCopy();

        MONEISetup.Get();
        Assert.IsFalse(MONEISetup.Enabled, 'Enabled must be false after the environment-copy cleanup.');
        Assert.IsFalse(MONEISetup.HasAPIKey(), 'The API key must be deleted by the environment-copy cleanup.');
    end;

    local procedure ResetSetup(var MONEISetup: Record "MONEI Setup")
    begin
        MONEISetup.DeleteAll();
        MONEISetup.Init();
        MONEISetup.Insert();
        MONEISetup.ClearAPIKey();
    end;

    local procedure SetReadyToEnable(var MONEISetup: Record "MONEI Setup")
    var
        BankAccount: Record "Bank Account";
        NoSeries: Record "No. Series";
    begin
        if not BankAccount.Get('MONEITEST') then begin
            BankAccount.Init();
            BankAccount."No." := 'MONEITEST';
            BankAccount.Insert();
        end;
        if not NoSeries.Get('MONEITEST') then begin
            NoSeries.Init();
            NoSeries.Code := 'MONEITEST';
            NoSeries.Insert();
        end;

        MONEISetup.SetAPIKey(TestKeyTok);
        MONEISetup."Clearing Account Type" := MONEISetup."Clearing Account Type"::"Bank Account";
        MONEISetup."Clearing Account No." := BankAccount."No.";
        MONEISetup."Payment Nos." := NoSeries.Code;
        MONEISetup.Modify();
    end;
}

namespace MONEI.Payments.Tests;

using Microsoft.Bank.BankAccount;
using Microsoft.Foundation.NoSeries;
using MONEI.Payments;
using System.TestLibraries.Utilities;

codeunit 70500900 "MNI Setup Tests"
{
    Subtype = Test;
    TestPermissions = Disabled;

    var
        Assert: Codeunit "Library Assert";
        TestKeyTok: Label 'pk_test_0123456789abcdef0123456789abcdef', Locked = true;

    [Test]
    procedure EnableWithoutKeyFails()
    var
        MNISetup: Record "MNI Setup";
    begin
        // Bug: links are attempted with no credentials.
        ResetSetup(MNISetup);
        SetReadyToEnable(MNISetup);
        MNISetup.ClearAPIKey();

        asserterror MNISetup.Validate(Enabled, true);

        Assert.ExpectedError('Set the MONEI API key before you enable MONEI.');
    end;

    [Test]
    procedure UnknownKeyPrefixIsRefusedAndLiveKeySetsLiveMode()
    var
        MNISetup: Record "MNI Setup";
    begin
        // Bug: the mode derivation falls back to test, and live rows are never polled.
        ResetSetup(MNISetup);

        MNISetup.SetAPIKey('  mk_live_0123456789abcdef  ');

        MNISetup.Get();
        Assert.IsTrue(MNISetup."Key Live Mode", 'An mk_live_ key must set Key Live Mode.');
        Assert.IsTrue(MNISetup.HasAPIKey(), 'The live key must be stored.');

        // asserterror rolls back the transaction, so it comes last.
        asserterror MNISetup.SetAPIKey('sk_live_0123456789abcdef');

        Assert.ExpectedError('The API key is not valid.');
    end;

    [Test]
    procedure EnableWithoutPaymentNosFails()
    var
        MNISetup: Record "MNI Setup";
    begin
        // Bug: receipt posting fails on every sync.
        ResetSetup(MNISetup);
        SetReadyToEnable(MNISetup);
        MNISetup."Payment Nos." := '';
        MNISetup.Modify();

        asserterror MNISetup.Validate(Enabled, true);

        Assert.ExpectedError('Select the payment number series before you enable MONEI.');
    end;

    [Test]
    procedure EnableWithMissingBankAccountFails()
    var
        MNISetup: Record "MNI Setup";
    begin
        // Bug: MONEI is enabled with a clearing bank account that does not exist, and every receipt fails at posting.
        ResetSetup(MNISetup);
        SetReadyToEnable(MNISetup);
        MNISetup."Clearing Account No." := 'MONEINONE';
        MNISetup.Modify();

        asserterror MNISetup.Validate(Enabled, true);

        Assert.ExpectedError('Select a clearing account that exists before you enable MONEI.');
    end;

    [Test]
    procedure EnableWithBlankGLAccountFails()
    var
        MNISetup: Record "MNI Setup";
    begin
        // Bug: MONEI is enabled with no clearing G/L account, and every receipt fails at posting.
        ResetSetup(MNISetup);
        SetReadyToEnable(MNISetup);
        MNISetup.Validate("Clearing Account Type", MNISetup."Clearing Account Type"::"G/L Account");
        MNISetup.Modify();

        asserterror MNISetup.Validate(Enabled, true);

        Assert.ExpectedError('Select a clearing account that exists before you enable MONEI.');
    end;

    [Test]
    procedure KeyIsNotStoredInAnyTableField()
    var
        MNISetup: Record "MNI Setup";
        SetupRecordRef: RecordRef;
        SetupFieldRef: FieldRef;
        FieldIndex: Integer;
    begin
        // Bug: the key is exported with the company data.
        ResetSetup(MNISetup);

        MNISetup.SetAPIKey(TestKeyTok);

        Assert.IsTrue(MNISetup.HasAPIKey(), 'The key must be stored in isolated storage.');
        MNISetup.Get();
        SetupRecordRef.GetTable(MNISetup);
        for FieldIndex := 1 to SetupRecordRef.FieldCount() do begin
            SetupFieldRef := SetupRecordRef.FieldIndex(FieldIndex);
            Assert.AreEqual(0, StrPos(Format(SetupFieldRef.Value()), TestKeyTok), StrSubstNo('Field %1 holds the API key.', SetupFieldRef.Name()));
        end;
    end;

    [Test]
    procedure EnvironmentCopyCleanupDisablesAndDeletesKey()
    var
        MNISetup: Record "MNI Setup";
    begin
        // Bug: a sandbox copy of production cancels and creates live MONEI payments.
        // The Environment Cleanup event is internal to the System Application, so the test calls
        // the procedure that the OnClearCompanyConfig subscriber runs.
        ResetSetup(MNISetup);
        SetReadyToEnable(MNISetup);
        MNISetup.Validate(Enabled, true);
        MNISetup.Modify();

        MNISetup.ClearForEnvironmentCopy();

        MNISetup.Get();
        Assert.IsFalse(MNISetup.Enabled, 'Enabled must be false after the environment-copy cleanup.');
        Assert.IsFalse(MNISetup.HasAPIKey(), 'The API key must be deleted by the environment-copy cleanup.');
    end;

    local procedure ResetSetup(var MNISetup: Record "MNI Setup")
    begin
        MNISetup.DeleteAll();
        MNISetup.Init();
        MNISetup.Insert();
        MNISetup.ClearAPIKey();
    end;

    local procedure SetReadyToEnable(var MNISetup: Record "MNI Setup")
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

        MNISetup.SetAPIKey(TestKeyTok);
        MNISetup."Clearing Account Type" := MNISetup."Clearing Account Type"::"Bank Account";
        MNISetup."Clearing Account No." := BankAccount."No.";
        MNISetup."Payment Nos." := NoSeries.Code;
        MNISetup.Modify();
    end;
}

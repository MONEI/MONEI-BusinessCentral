namespace MONEI.Payments;

using Microsoft.Bank.BankAccount;
using Microsoft.Finance.GeneralLedger.Account;
using Microsoft.Foundation.NoSeries;
using Microsoft.Sales.Document;

table 70500000 "MONEI Setup"
{
    Caption = 'MONEI Setup';
    DataClassification = CustomerContent;
    Access = Internal;
    Extensible = false;
    // Every user reads Setup: the payment-service subscriber and BaseApp's Record Set Management read it
    // when a sales document page opens a new record and on every invoice render. It holds no secret.
    InherentPermissions = RX;
    InherentEntitlements = RX;

    fields
    {
        field(1; "Primary Key"; Code[10])
        {
            Caption = 'Primary Key';
            DataClassification = SystemMetadata;
        }
        field(2; Enabled; Boolean)
        {
            Caption = 'Enabled';

            trigger OnValidate()
            begin
                if not Rec.Enabled then
                    exit;
                CheckReadyToEnable();
                // BaseApp adds a payment service to documents only while it is enabled, so an earlier Always Include did nothing.
                if Rec."Always Include on Documents" then
                    UpdateOpenSalesInvoices();
            end;
        }
        field(3; "Key Live Mode"; Boolean)
        {
            Caption = 'Key Live Mode';
            Editable = false;
        }
        field(4; "Always Include on Documents"; Boolean)
        {
            Caption = 'Always Include on Documents';

            trigger OnValidate()
            begin
                UpdateOpenSalesInvoices();
            end;
        }
        field(5; "Clearing Account Type"; Option)
        {
            Caption = 'Clearing Account Type';
            OptionMembers = "Bank Account","G/L Account";
            OptionCaption = 'Bank Account,G/L Account';

            trigger OnValidate()
            begin
                if Rec."Clearing Account Type" <> xRec."Clearing Account Type" then
                    Rec."Clearing Account No." := '';
            end;
        }
        field(6; "Clearing Account No."; Code[20])
        {
            Caption = 'Clearing Account No.';
            TableRelation = if ("Clearing Account Type" = const("Bank Account")) "Bank Account"
            else
            if ("Clearing Account Type" = const("G/L Account")) "G/L Account" where("Account Type" = const(Posting), Blocked = const(false));
        }
        field(7; "Payment Nos."; Code[20])
        {
            Caption = 'Payment Nos.';
            TableRelation = "No. Series";
        }
        field(8; "Link Grace Days"; Integer)
        {
            Caption = 'Link Grace Days';
            InitValue = 30;
            MinValue = 0;
        }
    }

    keys
    {
        key(PK; "Primary Key")
        {
            Clustered = true;
        }
    }

    trigger OnDelete()
    begin
        DeleteAPIKey();
    end;

    var
        // The API client reads the key with the same name. No procedure returns the key: internalsVisibleTo would expose it.
        APIKeyStorageTok: Label 'MONEI-API-Key', Locked = true;
        APIKeyMissingErr: Label 'Set the MONEI API key before you enable MONEI.';
        APIKeyPrefixErr: Label 'The API key is not valid. A MONEI API key starts with pk_live_, pk_test_, mk_live_ or mk_test_.';
        ClearingAccountMissingErr: Label 'Select a clearing account that exists before you enable MONEI.';
        PaymentNosMissingErr: Label 'Select the payment number series before you enable MONEI.';
        UpdateOpenInvoicesQst: Label 'Do you want to update the sales invoices that are not posted yet with this payment service setting?';

    [NonDebuggable]
    procedure SetAPIKey(NewKey: Text)
    var
        SecretKey: SecretText;
    begin
        NewKey := NewKey.Trim();
        if NewKey.StartsWith('pk_live_') or NewKey.StartsWith('mk_live_') then
            Rec."Key Live Mode" := true
        else
            if NewKey.StartsWith('pk_test_') or NewKey.StartsWith('mk_test_') then
                Rec."Key Live Mode" := false
            else
                Error(APIKeyPrefixErr);

        SecretKey := NewKey;
        IsolatedStorage.Set(APIKeyStorageTok, SecretKey, DataScope::Company);
        Rec.Modify();
    end;

    procedure ClearAPIKey()
    begin
        DeleteAPIKey();
        Rec.Enabled := false;
        Rec."Key Live Mode" := false;
        Rec.Modify();
    end;

    procedure HasAPIKey(): Boolean
    begin
        exit(IsolatedStorage.Contains(APIKeyStorageTok, DataScope::Company));
    end;

    /// <summary>
    /// Runs when an environment copy cleans the company, so a sandbox copy of production never calls MONEI with the live key.
    /// </summary>
    procedure ClearForEnvironmentCopy()
    begin
        if Rec.Get() then
            ClearAPIKey()
        else
            DeleteAPIKey();
    end;

    local procedure DeleteAPIKey()
    begin
        if IsolatedStorage.Contains(APIKeyStorageTok, DataScope::Company) then
            IsolatedStorage.Delete(APIKeyStorageTok, DataScope::Company);
    end;

    local procedure UpdateOpenSalesInvoices()
    var
        SalesHeader: Record "Sales Header";
    begin
        // The payment-service subscriber reads Setup from the database, so the new value must be stored first.
        Rec.Modify();
        if not GuiAllowed() then
            exit;
        if not Confirm(UpdateOpenInvoicesQst) then
            exit;

        SalesHeader.SetRange("Document Type", SalesHeader."Document Type"::Invoice);
        if SalesHeader.FindSet(true) then
            repeat
                SalesHeader.SetDefaultPaymentServices();
                SalesHeader.Modify();
            until SalesHeader.Next() = 0;
    end;

    local procedure CheckReadyToEnable()
    var
        BankAccount: Record "Bank Account";
        GLAccount: Record "G/L Account";
    begin
        if not HasAPIKey() then
            Error(APIKeyMissingErr);

        case Rec."Clearing Account Type" of
            Rec."Clearing Account Type"::"Bank Account":
                if (Rec."Clearing Account No." = '') or not BankAccount.Get(Rec."Clearing Account No.") then
                    Error(ClearingAccountMissingErr);
            Rec."Clearing Account Type"::"G/L Account":
                if (Rec."Clearing Account No." = '') or not GLAccount.Get(Rec."Clearing Account No.") then
                    Error(ClearingAccountMissingErr);
        end;

        if Rec."Payment Nos." = '' then
            Error(PaymentNosMissingErr);
    end;
}

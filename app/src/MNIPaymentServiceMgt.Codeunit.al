namespace MONEI.Payments;

using Microsoft.Bank.Setup;
using Microsoft.Sales.History;
using System.Globalization;

/// <summary>
/// Registers MONEI in Business Central's Payment Services and puts the MONEI payment link on posted sales invoices.
/// </summary>
codeunit 70500002 "MNI Payment Service Mgt."
{
    Access = Internal;
    TableNo = "Payment Reporting Argument";

    var
        ServiceNameTxt: Label 'MONEI';
        ServiceDescriptionTxt: Label 'Your customer pays the invoice online by card, Bizum or another payment method through a MONEI payment link.';
        PayWithMONEITxt: Label 'Pay with MONEI';
        TermsOfServiceUrlTok: Label 'https://monei.com/legal-notice/', Locked = true;
        LogoResourceTok: Label 'monei-logo.png', Locked = true;

    trigger OnRun()
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        MNIPayments: Codeunit "MNI Payments";
        DocumentRecordRef: RecordRef;
        Link: Text;
    begin
        // BaseApp does not check the result of this codeunit, so an error here aborts the whole report. Never raise.
        if Rec."Document Record ID".TableNo() <> Database::"Sales Invoice Header" then
            exit;
        if not DocumentRecordRef.Get(Rec."Document Record ID") then
            exit;
        DocumentRecordRef.SetTable(SalesInvoiceHeader);

        Link := MNIPayments.GetLink(SalesInvoiceHeader);
        if Link = '' then
            exit;
        if not Rec.TrySetTargetURL(Link) then
            exit;

        SetURLCaption(Rec, SalesInvoiceHeader."Language Code");
        SetLogo(Rec);
        Rec.Modify(true);
    end;

    local procedure SetURLCaption(var PaymentReportingArgument: Record "Payment Reporting Argument"; LanguageCode: Code[10])
    var
        Language: Codeunit Language;
        CurrentLanguageId: Integer;
    begin
        CurrentLanguageId := GlobalLanguage();
        GlobalLanguage(Language.GetLanguageIdOrDefault(LanguageCode));
        PaymentReportingArgument."URL Caption" := PayWithMONEITxt;
        GlobalLanguage(CurrentLanguageId);
    end;

    local procedure SetLogo(var PaymentReportingArgument: Record "Payment Reporting Argument")
    var
        LogoInStream: InStream;
        LogoOutStream: OutStream;
    begin
        NavApp.GetResource(LogoResourceTok, LogoInStream);
        PaymentReportingArgument.Logo.CreateOutStream(LogoOutStream);
        CopyStream(LogoOutStream, LogoInStream);
    end;

    [EventSubscriber(ObjectType::Table, Database::"Payment Service Setup", 'OnRegisterPaymentServices', '', false, false)]
    local procedure RegisterPaymentService(var PaymentServiceSetup: Record "Payment Service Setup")
    var
        MNISetup: Record "MNI Setup";
    begin
        // Page 1060 Payment Services allows delete, which deletes the MONEI Setup record.
        if not MNISetup.Get() then
            exit;

        // Available is never set here: BaseApp's LoadSet only sets it to true, so a preset value puts MONEI on every invoice.
        InitPaymentServiceSetup(PaymentServiceSetup, MNISetup);
        PaymentServiceSetup."Setup Page ID" := Page::"MNI Setup";
        PaymentServiceSetup."Terms of Service" := TermsOfServiceUrlTok;
        PaymentServiceSetup.Enabled := MNISetup.Enabled;
        PaymentServiceSetup."Always Include on Documents" := MNISetup."Always Include on Documents";
        PaymentServiceSetup.Insert(true);
    end;

    [EventSubscriber(ObjectType::Table, Database::"Payment Service Setup", 'OnRegisterPaymentServiceProviders', '', false, false)]
    local procedure RegisterPaymentServiceProvider(var PaymentServiceSetup: Record "Payment Service Setup")
    var
        MNISetup: Record "MNI Setup";
    begin
        InitPaymentServiceSetup(PaymentServiceSetup, MNISetup);
        PaymentServiceSetup.Insert(true);
    end;

    local procedure InitPaymentServiceSetup(var PaymentServiceSetup: Record "Payment Service Setup"; MNISetup: Record "MNI Setup")
    begin
        Clear(PaymentServiceSetup);
        PaymentServiceSetup."Setup Record ID" := MNISetup.RecordId();
        PaymentServiceSetup.AssignPrimaryKey(PaymentServiceSetup);
        PaymentServiceSetup."Management Codeunit ID" := Codeunit::"MNI Payment Service Mgt.";
        PaymentServiceSetup.Name := ServiceNameTxt;
        PaymentServiceSetup.Description := ServiceDescriptionTxt;
    end;

    [EventSubscriber(ObjectType::Table, Database::"Payment Service Setup", 'OnCreatePaymentService', '', false, false)]
    local procedure CreatePaymentService(var PaymentServiceSetup: Record "Payment Service Setup")
    var
        MNISetup: Record "MNI Setup";
    begin
        if PaymentServiceSetup."Management Codeunit ID" <> Codeunit::"MNI Payment Service Mgt." then
            exit;

        if not MNISetup.Get() then begin
            MNISetup.Init();
            MNISetup.Insert();
        end;
        Commit();
        Page.RunModal(Page::"MNI Setup", MNISetup);
    end;
}

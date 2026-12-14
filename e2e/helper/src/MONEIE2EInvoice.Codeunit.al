namespace MONEI.Payments.E2E;

using Microsoft.Inventory.Item;
using Microsoft.Sales.Customer;
using Microsoft.Sales.Document;
using Microsoft.Sales.History;
using Microsoft.Sales.Posting;

/// <summary>
/// Posts an EUR sales invoice to a new ES customer, for the e2e specs. Run it with Codeunit.Run after SetInvoice,
/// so a posting error comes back as text. It copies the customer posting groups and the item from a posted
/// CRONUS demo invoice, because that combination is known to post.
/// </summary>
codeunit 70500961 "MONEI E2E Invoice"
{
    var
        AmountInclVAT: Decimal;
        CustomerEmail: Text[80];
        PostedInvoiceNo: Code[20];
        PaymentMethodTok: Label 'MONEIE2E', Locked = true;
        AmountMismatchErr: Label 'The invoice total is %1, not %2.', Comment = '%1 = actual, %2 = expected', Locked = true;
        NoTemplateErr: Label 'No posted sales invoice line of type Item in the demo data to copy the setup from.', Locked = true;

    trigger OnRun()
    var
        Customer: Record Customer;
        SalesHeader: Record "Sales Header";
        TemplateLine: Record "Sales Invoice Line";
    begin
        FindTemplateLine(TemplateLine);
        CreateCustomer(TemplateLine, Customer);
        CreateInvoice(Customer, TemplateLine."No.", SalesHeader);

        // The sales document pages call this on a new record; a header made in code must call it too.
        SalesHeader.SetDefaultPaymentServices();
        SalesHeader.Modify();
        SalesHeader.Ship := true;
        SalesHeader.Invoice := true;
        Codeunit.Run(Codeunit::"Sales-Post", SalesHeader);
        PostedInvoiceNo := SalesHeader."Last Posting No.";
    end;

    procedure SetInvoice(NewAmountInclVAT: Decimal; NewCustomerEmail: Text[80])
    begin
        AmountInclVAT := NewAmountInclVAT;
        CustomerEmail := NewCustomerEmail;
    end;

    procedure GetPostedInvoiceNo(): Code[20]
    begin
        exit(PostedInvoiceNo);
    end;

    local procedure FindTemplateLine(var TemplateLine: Record "Sales Invoice Line")
    var
        Item: Record Item;
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        TemplateLine.SetRange(Type, TemplateLine.Type::Item);
        TemplateLine.SetFilter("No.", '<>%1', '');
        if TemplateLine.FindSet() then
            repeat
                if SalesInvoiceHeader.Get(TemplateLine."Document No.") and Item.Get(TemplateLine."No.") then
                    if (SalesInvoiceHeader."Currency Code" = '') and not Item.Blocked and not Item."Sales Blocked" then
                        exit;
            until TemplateLine.Next() = 0;
        Error(NoTemplateErr);
    end;

    local procedure CreateCustomer(TemplateLine: Record "Sales Invoice Line"; var Customer: Record Customer)
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        TemplateCustomer: Record Customer;
    begin
        SalesInvoiceHeader.Get(TemplateLine."Document No.");
        TemplateCustomer.Get(SalesInvoiceHeader."Bill-to Customer No.");

        Customer.Init();
        Customer.Insert(true);
        Customer.Name := 'MONEI e2e buyer';
        Customer."Country/Region Code" := 'ES';
        Customer."E-Mail" := CustomerEmail;
        Customer."Customer Posting Group" := TemplateCustomer."Customer Posting Group";
        Customer."Gen. Bus. Posting Group" := TemplateCustomer."Gen. Bus. Posting Group";
        Customer."VAT Bus. Posting Group" := TemplateCustomer."VAT Bus. Posting Group";
        Customer."Payment Terms Code" := TemplateCustomer."Payment Terms Code";
        // No balancing account: a payment method with one blocks payment services, and ES posting needs a method.
        Customer."Payment Method Code" := PaymentMethodTok;
        Customer.Modify(true);
    end;

    local procedure CreateInvoice(Customer: Record Customer; ItemNo: Code[20]; var SalesHeader: Record "Sales Header")
    var
        SalesLine: Record "Sales Line";
    begin
        SalesHeader.Init();
        SalesHeader."Document Type" := SalesHeader."Document Type"::Invoice;
        SalesHeader.Insert(true);
        SalesHeader.Validate("Sell-to Customer No.", Customer."No.");
        // The demo company's work date is years away; a merchant posts invoices today, and Sync posts receipts today.
        SalesHeader.Validate("Posting Date", Today());
        SalesHeader.Validate("Prices Including VAT", true);
        SalesHeader.Validate("Payment Method Code", PaymentMethodTok);
        SalesHeader.Modify(true);

        SalesLine.Init();
        SalesLine."Document Type" := SalesHeader."Document Type";
        SalesLine."Document No." := SalesHeader."No.";
        SalesLine."Line No." := 10000;
        SalesLine.Insert(true);
        SalesLine.Validate(Type, SalesLine.Type::Item);
        SalesLine.Validate("No.", ItemNo);
        SalesLine.Validate(Quantity, 1);
        SalesLine.Validate("Unit Price", AmountInclVAT);
        SalesLine.Validate("Line Discount %", 0);
        SalesLine.Modify(true);

        SalesHeader.CalcFields("Amount Including VAT");
        if SalesHeader."Amount Including VAT" <> AmountInclVAT then
            Error(AmountMismatchErr, SalesHeader."Amount Including VAT", AmountInclVAT);
    end;
}

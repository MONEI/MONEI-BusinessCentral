namespace MONEI.Payments;

page 70500000 "MONEI Setup"
{
    Caption = 'MONEI Setup';
    PageType = Card;
    SourceTable = "MONEI Setup";
    ApplicationArea = All;
    UsageCategory = Administration;
    InsertAllowed = false;
    DeleteAllowed = false;

    layout
    {
        area(Content)
        {
            group(General)
            {
                Caption = 'General';

                field(Enabled; Rec.Enabled)
                {
                    ToolTip = 'Specifies if MONEI payment links are added to posted sales invoices.';
                }
                field("Always Include on Documents"; Rec."Always Include on Documents")
                {
                    ToolTip = 'Specifies if MONEI is added to every new sales document as a payment service.';
                }
                field("Link Grace Days"; Rec."Link Grace Days")
                {
                    ToolTip = 'Specifies how many days after the invoice due date the payment link stays valid.';
                }
            }
            group(APIKey)
            {
                Caption = 'API Key';

                field(NewAPIKey; NewAPIKey)
                {
                    Caption = 'API Key';
                    ToolTip = 'Specifies the API key of your MONEI account. The key is kept in isolated storage and is never shown again.';
                    ExtendedDatatype = Masked;

                    trigger OnValidate()
                    begin
                        SetAPIKey();
                    end;
                }
                field(KeySet; IsKeySet)
                {
                    Caption = 'Key Set';
                    ToolTip = 'Specifies if an API key is saved.';
                    Editable = false;
                }
                field("Key Live Mode"; Rec."Key Live Mode")
                {
                    ToolTip = 'Specifies if the saved API key is a live key. Payment links made with a test key cannot be paid with real money.';
                }
            }
            group(Posting)
            {
                Caption = 'Posting';

                field("Clearing Account Type"; Rec."Clearing Account Type")
                {
                    ToolTip = 'Specifies the type of the account that receives the balancing entry of each MONEI payment.';
                }
                field("Clearing Account No."; Rec."Clearing Account No.")
                {
                    ToolTip = 'Specifies the account that receives the balancing entry of each MONEI payment.';
                }
                field("Payment Nos."; Rec."Payment Nos.")
                {
                    ToolTip = 'Specifies the number series for the document numbers of posted MONEI payments.';
                }
            }
        }
    }

    actions
    {
        area(Processing)
        {
            action(ClearAPIKey)
            {
                Caption = 'Clear API Key';
                ToolTip = 'Delete the saved API key. MONEI is disabled until you set a new key.';
                Image = Delete;

                trigger OnAction()
                begin
                    Rec.ClearAPIKey();
                    IsKeySet := Rec.HasAPIKey();
                end;
            }
            action(ScheduleSync)
            {
                Caption = 'Schedule Sync';
                ToolTip = 'Create the job queue entry that checks MONEI for paid invoices every 5 minutes. If it exists and stopped, it starts again.';
                Image = Calendar;

                trigger OnAction()
                var
                    MONEISyncJob: Codeunit "MONEI Sync Job";
                begin
                    MONEISyncJob.ScheduleSync();
                    Message(SyncScheduledMsg);
                end;
            }
        }
        area(Promoted)
        {
            actionref(ClearAPIKey_Promoted; ClearAPIKey)
            {
            }
            actionref(ScheduleSync_Promoted; ScheduleSync)
            {
            }
        }
    }

    var
        [NonDebuggable]
        NewAPIKey: Text;
        IsKeySet: Boolean;
        SyncScheduledMsg: Label 'MONEI payments are checked every 5 minutes by the job queue.';

    trigger OnOpenPage()
    begin
        if not Rec.Get() then begin
            Rec.Init();
            Rec.Insert();
        end;
    end;

    trigger OnAfterGetRecord()
    begin
        IsKeySet := Rec.HasAPIKey();
    end;

    [NonDebuggable]
    local procedure SetAPIKey()
    begin
        Rec.SetAPIKey(NewAPIKey);
        Clear(NewAPIKey);
        IsKeySet := Rec.HasAPIKey();
    end;
}

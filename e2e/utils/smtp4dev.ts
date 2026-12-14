import { expect } from '@playwright/test';
import { inflateSync } from 'node:zlib';

// Reads mail that BC sent to smtp4dev on the runner (SMTP 2525, API on SMTP4DEV_URL).

interface MessageSummary {
  id: string;
  subject: string;
}

interface MessagePart {
  id: string;
  // smtp4dev names a part "<file name> - <MIME type>".
  name: string;
  isAttachment: boolean;
  childParts?: MessagePart[];
}

export interface Attachment {
  name: string;
  bytes: Buffer;
}

function buildApiUrl(path: string): string {
  return new URL(path, process.env.SMTP4DEV_URL ?? 'http://localhost:5000').toString();
}

async function getJson<T>(path: string): Promise<T> {
  const response = await fetch(buildApiUrl(path));
  if (!response.ok) {
    throw new Error(`smtp4dev GET ${path} answered ${response.status}: ${await response.text()}`);
  }
  return (await response.json()) as T;
}

async function getBytes(path: string): Promise<Buffer> {
  const response = await fetch(buildApiUrl(path));
  if (!response.ok) {
    throw new Error(`smtp4dev GET ${path} answered ${response.status}: ${await response.text()}`);
  }
  return Buffer.from(await response.arrayBuffer());
}

async function getText(path: string): Promise<string> {
  return (await getBytes(path)).toString('utf8');
}

async function listMessages(): Promise<MessageSummary[]> {
  // smtp4dev 3.16.1 (pinned in e2e.yml) returns a paged result.
  return (await getJson<{ results: MessageSummary[] }>('/api/messages?pageSize=200')).results;
}

export async function findMessage(subjectContains: string, timeout = 60_000): Promise<MessageSummary> {
  let match: MessageSummary | undefined;
  await expect
    .poll(
      async () => {
        match = (await listMessages()).find((message) => message.subject.includes(subjectContains));
        return match !== undefined;
      },
      { message: `no smtp4dev message with "${subjectContains}" in the subject`, timeout },
    )
    .toBe(true);
  return match!;
}

// BC sends the invoice email as HTML.
export async function readBody(messageId: string): Promise<string> {
  return getText(`/api/messages/${messageId}/html`);
}

export async function readAttachments(messageId: string): Promise<Attachment[]> {
  const message = await getJson<{ parts: MessagePart[] }>(`/api/messages/${messageId}`);
  const attachments: Attachment[] = [];
  const visit = async (parts: MessagePart[] = []): Promise<void> => {
    for (const part of parts) {
      if (part.isAttachment) {
        attachments.push({
          name: part.name.replace(/ - [^ ]+$/, ''),
          bytes: await getBytes(`/api/messages/${messageId}/part/${part.id}/content`),
        });
      }
      await visit(part.childParts);
    }
  };
  await visit(message.parts);
  return attachments;
}

// The text of a PDF with every Flate stream inflated: link annotations often sit in compressed object streams.
export function readPdfText(pdf: Buffer): string {
  const texts = [pdf.toString('latin1')];
  let start = pdf.indexOf('stream');
  while (start >= 0) {
    let dataStart = start + 'stream'.length;
    if (pdf[dataStart] === 0x0d) dataStart++;
    if (pdf[dataStart] === 0x0a) dataStart++;
    const end = pdf.indexOf('endstream', dataStart);
    if (end < 0) break;
    try {
      texts.push(inflateSync(pdf.subarray(dataStart, end)).toString('latin1'));
    } catch {
      // Not a Flate stream (an image, or a filter other than Flate).
    }
    start = pdf.indexOf('stream', end + 'endstream'.length);
  }
  return texts.join('\n');
}

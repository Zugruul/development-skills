// An invented site for the tests of the guided set-up. No value here is real.
import {readDefinition, type Definition} from '../src/setup/definition.js';

export const ID = '123456789012345678';
export const SECRET = 'invented_secret-AbCdEf0123456789';
export const ROOM = '998877665544332211';

/* eslint-disable @typescript-eslint/no-explicit-any */
export const example = (): any => ({
  id: 'example-chat',
  title: 'Example Chat set-up',
  note: 'the final application',
  steps: [
    {
      name: 'Application', why: 'People see this name.',
      do: [
        {text: 'Open the applications and press New Application.', open: {label: 'the applications', url: 'https://chat.example.test/apps'}},
        {text: 'Give it this name.', copy: {label: 'the name', text: 'Example Shop'}},
        {text: 'Page General: copy the Application ID.'},
      ],
      field: {id: 'app_id', label: 'Application ID', secret: false, env: 'EXAMPLE_APP_ID', pattern: '^[0-9]{15,20}$', form: 'It has 15 to 20 digits', example: ID},
    },
    {
      name: 'Sign-in', why: 'The site needs its secret.',
      do: [
        {text: 'Open the page Sign-in.', open: {label: 'the page Sign-in', url: 'https://chat.example.test/apps/{app_id}/oauth'}},
        {text: 'Press Reset Secret, then Copy.'},
      ],
      field: {id: 'app_secret', label: 'Client Secret', secret: true, env: 'EXAMPLE_APP_SECRET', pattern: '^[A-Za-z0-9_-]{32}$', form: 'It has 32 letters, digits, - and _', example: SECRET},
      check: {run: ['check-example', 'secret'], uses: ['app_id', 'app_secret'], busy: 'Example Chat is asked'},
    },
    {
      name: 'Room', why: 'Members see the room.',
      do: [{text: 'In Example Chat, right-click the room and press Copy ID.'}],
      field: {id: 'room_id', label: 'Room ID', secret: false, env: 'EXAMPLE_ROOM_ID', pattern: '^[0-9]{15,20}$', form: 'It has 15 to 20 digits', example: ROOM},
      check: {run: ['check-example', 'room'], uses: ['app_secret', 'room_id']},
    },
    {
      name: 'Real message', why: 'One message proves it.',
      do: [{text: 'Press Check. The application writes one message in the room.'}],
      after: ['Room'],
      check: {run: ['check-example', 'message'], uses: ['room_id']},
      ask: [{id: 'seen', text: 'Do you see the message?'}],
    },
  ],
});
export const step = (d: any, n: number): any => d.steps[n - 1];
/* eslint-enable @typescript-eslint/no-explicit-any */

export function definition(change?: (d: ReturnType<typeof example>) => void): Definition {
  const d = example();
  change?.(d);
  const r = readDefinition(d);
  if (!r.ok) throw new Error(JSON.stringify(r.faults));
  return r.def;
}

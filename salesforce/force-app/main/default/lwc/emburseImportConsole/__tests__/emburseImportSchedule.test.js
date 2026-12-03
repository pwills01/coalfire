// Jest tests of the schedule helpers (time zone names, day wording, time zone conversion).
// Written locally; NOT executed (no Jest setup exists in this folder yet).
import { describeDays, describeGap, formatClock, minutesAhead, shiftDays, timeZoneLabel, timeZoneShortLabel, zonedParts } from '../emburseImportUtils';

describe('timeZoneLabel', () => {
    it('names the known business and common US zones', () => {
        expect(timeZoneLabel('America/New_York')).toBe('ET (Eastern Time) - America/New_York');
        expect(timeZoneShortLabel('America/Denver')).toBe('MT (Mountain Time)');
    });

    it('falls back to the id for an unknown zone and to empty for none', () => {
        expect(timeZoneLabel('Africa/Nairobi')).toBe('Africa/Nairobi');
        expect(timeZoneLabel(undefined)).toBe('');
    });
});

describe('describeDays and formatClock', () => {
    it('words the common day sets', () => {
        expect(describeDays(['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'])).toBe('Every day');
        expect(describeDays(['MON', 'TUE', 'WED', 'THU', 'FRI'])).toBe('Weekdays (Mon to Fri)');
        expect(describeDays(['FRI', 'MON'])).toBe('Mon, Fri');
        expect(describeDays([])).toBe('Every day');
    });

    it('formats a 12 hour clock', () => {
        expect(formatClock(10, 0)).toBe('10:00 AM');
        expect(formatClock(0, 5)).toBe('12:05 AM');
        expect(formatClock(13, 30)).toBe('1:30 PM');
    });
});

describe('zonedParts and shiftDays', () => {
    it('reads the same instant in two zones', () => {
        const instant = '2026-11-27T15:00:00.000Z';
        expect(zonedParts(instant, 'America/New_York')).toEqual({ hour: 10, minute: 0, day: 'FRI' });
        expect(zonedParts(instant, 'America/Denver')).toEqual({ hour: 8, minute: 0, day: 'FRI' });
    });

    it('returns null for a missing or invalid instant', () => {
        expect(zonedParts(undefined, 'America/Denver')).toBeNull();
        expect(zonedParts('not a date', 'America/Denver')).toBeNull();
    });

    it('moves days across midnight in both directions', () => {
        expect(shiftDays(['MON', 'SUN'], -1)).toEqual(['SAT', 'SUN']);
        expect(shiftDays(['SAT'], 1)).toEqual(['SUN']);
        expect(shiftDays(['FRI', 'MON'], 0)).toEqual(['MON', 'FRI']);
    });
});

describe('minutesAhead and describeGap', () => {
    it('measures the gap between two zones in winter and in summer', () => {
        expect(minutesAhead('America/Denver', 'America/New_York', new Date('2026-11-27T15:00:00Z'))).toBe(120);
        expect(minutesAhead('America/Los_Angeles', 'America/New_York', new Date('2026-07-01T15:00:00Z'))).toBe(180);
        expect(minutesAhead('America/New_York', 'America/New_York')).toBe(0);
    });

    it('is negative when the other zone is behind and null for a bad zone', () => {
        expect(minutesAhead('America/New_York', 'America/Denver', new Date('2026-11-27T15:00:00Z'))).toBe(-120);
        expect(minutesAhead('Not/AZone', 'America/New_York')).toBeNull();
    });

    it('words the gap', () => {
        expect(describeGap(120)).toBe('2 hours');
        expect(describeGap(60)).toBe('1 hour');
        expect(describeGap(-570)).toBe('9 hours 30 minutes');
    });
});

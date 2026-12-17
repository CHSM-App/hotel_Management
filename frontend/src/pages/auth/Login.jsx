import { useRef, useState } from 'react';
import { Link, Navigate, useNavigate } from 'react-router-dom';
import { AnimatePresence, MotionConfig, motion } from 'framer-motion';
import { apiPost, ApiError } from '../../lib/api';
import { isLodgeUser, setSession } from '../../lib/auth';
import Req from '../../components/RequiredMark';
import './AuthLayout.css';
import './Login.css';

function EyeToggle({ shown, onClick }) {
  return (
    <button
      type="button"
      className="field__eye-toggle"
      onClick={onClick}
      aria-label={shown ? 'Hide password' : 'Show password'}
      aria-pressed={shown}
      tabIndex={-1}
    >
      {shown ? (
        <svg viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">
          <path
            d="M3 3l18 18M10.6 10.6a2.5 2.5 0 003.5 3.5M6.6 6.7C4.5 8.1 3 10 2 12c1.6 3.6 5 7 10 7 1.8 0 3.4-.4 4.8-1.1M17.4 15.4C19 14 20.2 12 22 12c-1-2-2.5-3.9-4.4-5.3-1.4-.7-3-1.1-4.8-1.1"
            stroke="currentColor"
            strokeWidth="1.6"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
        </svg>
      ) : (
        <svg viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">
          <path
            d="M2 12c1.6-3.6 5-7 10-7s8.4 3.4 10 7c-1.6 3.6-5 7-10 7s-8.4-3.4-10-7Z"
            stroke="currentColor"
            strokeWidth="1.6"
            strokeLinejoin="round"
          />
          <circle cx="12" cy="12" r="2.7" stroke="currentColor" strokeWidth="1.6" />
        </svg>
      )}
    </button>
  );
}

const initialForgotForm = { identifier: '', newPassword: '', confirmPassword: '', otp: '' };

// One entrance for the dialog's contents: each piece rises in turn.
const EASE = [0.22, 1, 0.36, 1];
const stack = {
  hidden: {},
  show: { transition: { staggerChildren: 0.07, delayChildren: 0.1 } },
  exit: { opacity: 0, y: -10, transition: { duration: 0.15 } },
};
const item = {
  hidden: { opacity: 0, y: 14 },
  show: { opacity: 1, y: 0, transition: { duration: 0.45, ease: EASE } },
};

function Banner({ innerRef, children }) {
  // Height opens up so the form below eases down, and the box shakes once to
  // say "no" without needing colour alone.
  return (
    <motion.div
      ref={innerRef}
      className="form-banner form-banner--error"
      role="alert"
      initial={{ opacity: 0, height: 0, marginBottom: 0 }}
      animate={{ opacity: 1, height: 'auto', marginBottom: 18, x: [0, -8, 8, -5, 5, 0] }}
      exit={{ opacity: 0, height: 0, marginBottom: 0 }}
      transition={{ duration: 0.25, x: { duration: 0.4, delay: 0.1 } }}
    >
      {children}
    </motion.div>
  );
}

const pitch = {
  hidden: {},
  show: { transition: { staggerChildren: 0.12, delayChildren: 0.25 } },
};

export default function Login() {
  const navigate = useNavigate();
  const [form, setForm] = useState({ identifier: '', password: '' });
  const [error, setError] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [showPassword, setShowPassword] = useState(false);
  const errorRef = useRef(null);
  const reportError = (message) => {
    setError(message);
    requestAnimationFrame(() => {
      errorRef.current?.scrollIntoView({ block: 'center', behavior: 'smooth' });
    });
  };

  // Swaps in for the sign-in form itself, the same way ProfileMenu's password
  // form swaps in for its "Change password" button — one card, one thing on
  // screen at a time, rather than a second page to navigate to.
  const [showForgot, setShowForgot] = useState(false);
  const [forgotForm, setForgotForm] = useState(initialForgotForm);
  const [forgotError, setForgotError] = useState('');
  const [forgotSubmitting, setForgotSubmitting] = useState(false);
  const [forgotDone, setForgotDone] = useState(false);
  const [showForgotPasswords, setShowForgotPasswords] = useState(false);
  const forgotErrorRef = useRef(null);
  const reportForgotError = (message) => {
    setForgotError(message);
    requestAnimationFrame(() => {
      forgotErrorRef.current?.scrollIntoView({ block: 'center', behavior: 'smooth' });
    });
  };
  // Which half of the reset is on screen. "details" collects who's resetting
  // and the new password, "code" collects the one-time code that proves it's
  // actually them — same split as ProfileMenu's own password-change form,
  // and for the same reason: nothing here proves account ownership besides
  // knowing the phone or email, so a code to that phone is what does.
  const [forgotStep, setForgotStep] = useState('details');
  // Masked destination the server reports, e.g. "+91 ******3210".
  const [forgotCodeSentTo, setForgotCodeSentTo] = useState('');

  const closeForgot = () => {
    setShowForgot(false);
    setForgotForm(initialForgotForm);
    setForgotError('');
    setForgotDone(false);
    setForgotStep('details');
    setForgotCodeSentTo('');
  };

  // Both passwords are validated here, before any code is sent — sending one
  // and then rejecting the form would spend a real WhatsApp message on a
  // mistake the browser could see on its own.
  const requestForgotCode = async () => {
    setForgotError('');

    if (!forgotForm.identifier.trim()) {
      reportForgotError('Enter your phone or email.');
      return;
    }
    if (forgotForm.newPassword.length < 8) {
      reportForgotError('New password must be at least 8 characters.');
      return;
    }
    if (forgotForm.newPassword !== forgotForm.confirmPassword) {
      reportForgotError('New password and confirmation don’t match.');
      return;
    }

    setForgotSubmitting(true);
    try {
      const res = await apiPost('/auth/forgot-password/send-otp', {
        identifier: forgotForm.identifier.trim(),
      });
      setForgotCodeSentTo(res?.phone || '');
      setForgotStep('code');
      setForgotForm((f) => ({ ...f, otp: '' }));
    } catch (err) {
      reportForgotError(err instanceof ApiError ? err.message : 'Could not send the code.');
    } finally {
      setForgotSubmitting(false);
    }
  };

  const handleForgotSendCode = async (e) => {
    e.preventDefault();
    await requestForgotCode();
  };

  const handleForgotSubmit = async (e) => {
    e.preventDefault();
    setForgotError('');

    if (!/^\d{6}$/.test(forgotForm.otp.trim())) {
      reportForgotError('Enter the 6-digit code sent to your phone.');
      return;
    }

    setForgotSubmitting(true);
    try {
      await apiPost('/auth/forgot-password', {
        identifier: forgotForm.identifier.trim(),
        newPassword: forgotForm.newPassword,
        otp: forgotForm.otp.trim(),
      });
      setForgotDone(true);
    } catch (err) {
      reportForgotError(err instanceof ApiError ? err.message : 'Could not reset your password.');
    } finally {
      setForgotSubmitting(false);
    }
  };

  // If they get here already signed in — a bookmark, a typed URL, or Back
  // reaching an entry older than the replace — send them on rather than show a
  // sign-in form to somebody who has already satisfied it. Below every hook,
  // so the early return can't change how many run.
  if (isLodgeUser()) {
    return <Navigate to="/dashboard" replace />;
  }

  const update = (key) => (e) => setForm((f) => ({ ...f, [key]: e.target.value }));

  const handleSubmit = async (e) => {
    e.preventDefault();
    setError('');

    if (!form.identifier.trim() || !form.password) {
      reportError('Enter your phone or email and your password.');
      return;
    }

    setSubmitting(true);
    try {
      const data = await apiPost('/auth/login', form);
      setSession({ token: data.token, role: data.role, name: data.name });
      // Asks the dashboard to play its opening splash once.
      try {
        sessionStorage.setItem('hm_splash', '1');
      } catch {
        /* storage blocked: no splash, nothing else lost */
      }
      // replace, not push: signing in is a transition, not a place. Leaving
      // /login on the stack means Back from the dashboard lands on a login
      // form the user has already satisfied.
      navigate('/dashboard', { replace: true });
    } catch (err) {
      reportError(err instanceof ApiError ? err.message : 'Could not sign in. Check your connection.');
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <MotionConfig reducedMotion="user">
      <div className="lg">
        {/* Photo: Neon Wang on Unsplash (Unsplash licence). Settles in slowly. */}
        <motion.img
          className="lg__bg"
          src="/login-bg.webp"
          alt=""
          initial={{ scale: 1.12 }}
          animate={{ scale: 1.02 }}
          transition={{ duration: 22, ease: 'easeOut' }}
        />
        <div className="lg__scrim" aria-hidden="true" />

        <header className="lg__top">
          <a href="/" className="lg__site">
            <svg viewBox="0 0 24 24" fill="none" aria-hidden="true">
              <path d="M19 12H5m6-6-6 6 6 6" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
            </svg>
            Back to website
          </a>
        </header>

        <main className="lg__stage">
          <motion.section className="lg__pitch" variants={pitch} initial="hidden" animate="show">
            <motion.h1 variants={item}>Your whole front desk, in one login.</motion.h1>
            <motion.p variants={item}>Bookings, check-in, bills and reports for your hotel or lodge.</motion.p>
            <motion.ul variants={item} className="lg__points">
              <li>Tape chart and room status</li>
              <li>GST or non-GST bills</li>
              <li>WhatsApp messages to guests</li>
              <li>Reports and accounts</li>
            </motion.ul>
            <motion.p variants={item} className="lg__note">
              Sign in from any browser. The same login works in the Android and Windows apps.
            </motion.p>
          </motion.section>

          <motion.div
            className="lg__card"
            initial={{ opacity: 0, y: 28 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ type: 'spring', stiffness: 130, damping: 20, delay: 0.2 }}
          >
            <a href="/" className="lg__brand">
              <img src="/logo.png" alt="" width="40" height="40" />
              Checkin Karo
            </a>
            <AnimatePresence mode="wait" initial={false}>
              {!showForgot ? (
                <motion.form
                  key="signin"
                  className="auth-card lg__form"
                  onSubmit={handleSubmit}
                  noValidate
                  variants={stack}
                  initial="hidden"
                  animate="show"
                  exit="exit"
                >
                  <motion.h2 variants={item}>Sign in</motion.h2>
                  <motion.p variants={item} className="auth-card__hint">
                    Sign in with the phone or email your lodge registered with.
                  </motion.p>

                  <AnimatePresence>{error && <Banner key={error} innerRef={errorRef}>{error}</Banner>}</AnimatePresence>

                  <motion.div variants={item} className="field">
                    <label htmlFor="identifier">
                      Phone or email
                      <Req />
                    </label>
                    <input
                      id="identifier"
                      type="text"
                      autoComplete="username"
                      value={form.identifier}
                      onChange={update('identifier')}
                      placeholder="9876543210 or you@lodge.com"
                    />
                  </motion.div>

                  <motion.div variants={item} className="field">
                    <div className="field__label-row">
                      <label htmlFor="password">
                        Password
                        <Req />
                      </label>
                      <button
                        type="button"
                        className="field__aux-link"
                        onClick={() => {
                          setShowForgot(true);
                          setError('');
                        }}
                      >
                        Forgot password?
                      </button>
                    </div>
                    <div className="field__input-wrap">
                      <input
                        id="password"
                        type={showPassword ? 'text' : 'password'}
                        autoComplete="current-password"
                        value={form.password}
                        onChange={update('password')}
                        placeholder="••••••••"
                      />
                      <EyeToggle shown={showPassword} onClick={() => setShowPassword((v) => !v)} />
                    </div>
                  </motion.div>

                  <motion.button
                    variants={item}
                    className="btn-primary"
                    type="submit"
                    disabled={submitting}
                    whileHover={submitting ? undefined : { y: -2 }}
                    whileTap={submitting ? undefined : { scale: 0.98 }}
                  >
                    {submitting && <span className="lg__spin" aria-hidden="true" />}
                    {submitting ? 'Signing in…' : 'Sign in'}
                    {!submitting && (
                      <svg className="lg__arrow" viewBox="0 0 24 24" fill="none" aria-hidden="true">
                        <path d="M5 12h14m-6-6 6 6-6 6" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
                      </svg>
                    )}
                  </motion.button>
                </motion.form>
              ) : (
                <motion.form
                  key="forgot"
                  className="auth-card lg__form"
                  onSubmit={forgotStep === 'details' ? handleForgotSendCode : handleForgotSubmit}
                  noValidate
                  variants={stack}
                  initial="hidden"
                  animate="show"
                  exit="exit"
                >
                  <motion.h2 variants={item}>Reset password</motion.h2>
                  {!forgotDone && (
                    <motion.p variants={item} className="auth-card__hint">
                      {forgotStep === 'details'
                        ? 'Enter the phone or email your lodge registered with, and choose a new password.'
                        : forgotCodeSentTo
                          ? `Enter the 6-digit code sent to ${forgotCodeSentTo}.`
                          : 'Enter the 6-digit code sent to your phone.'}
                    </motion.p>
                  )}

                  <AnimatePresence>
                    {forgotError && <Banner key={forgotError} innerRef={forgotErrorRef}>{forgotError}</Banner>}
                  </AnimatePresence>

                  {forgotDone && (
                    <motion.div
                      className="form-banner form-banner--info"
                      initial={{ opacity: 0, scale: 0.92 }}
                      animate={{ opacity: 1, scale: 1 }}
                      transition={{ type: 'spring', stiffness: 300, damping: 20 }}
                    >
                      Password updated. You can sign in with your new password now.
                    </motion.div>
                  )}

                  {!forgotDone && forgotStep === 'details' && (
                    <>
                      <motion.div variants={item} className="field">
                        <label htmlFor="forgotIdentifier">
                          Phone or email
                          <Req />
                        </label>
                        <input
                          id="forgotIdentifier"
                          type="text"
                          autoComplete="username"
                          value={forgotForm.identifier}
                          onChange={(e) => setForgotForm((f) => ({ ...f, identifier: e.target.value }))}
                          placeholder="9876543210 or you@lodge.com"
                        />
                      </motion.div>

                      <motion.div variants={item} className="field">
                        <label htmlFor="forgotNewPassword">
                          New password
                          <Req />
                        </label>
                        <div className="field__input-wrap">
                          <input
                            id="forgotNewPassword"
                            type={showForgotPasswords ? 'text' : 'password'}
                            autoComplete="new-password"
                            value={forgotForm.newPassword}
                            onChange={(e) => setForgotForm((f) => ({ ...f, newPassword: e.target.value }))}
                          />
                          <EyeToggle
                            shown={showForgotPasswords}
                            onClick={() => setShowForgotPasswords((v) => !v)}
                          />
                        </div>
                      </motion.div>

                      <motion.div variants={item} className="field">
                        <label htmlFor="forgotConfirmPassword">
                          Confirm new password
                          <Req />
                        </label>
                        <div className="field__input-wrap">
                          <input
                            id="forgotConfirmPassword"
                            type={showForgotPasswords ? 'text' : 'password'}
                            autoComplete="new-password"
                            value={forgotForm.confirmPassword}
                            onChange={(e) => setForgotForm((f) => ({ ...f, confirmPassword: e.target.value }))}
                          />
                          <EyeToggle
                            shown={showForgotPasswords}
                            onClick={() => setShowForgotPasswords((v) => !v)}
                          />
                        </div>
                      </motion.div>
                    </>
                  )}

                  {!forgotDone && forgotStep === 'code' && (
                    <>
                      <motion.div variants={item} className="field">
                        <label htmlFor="forgotOtp">
                          Verification code
                          <Req />
                        </label>
                        <input
                          id="forgotOtp"
                          type="text"
                          inputMode="numeric"
                          autoComplete="one-time-code"
                          maxLength={6}
                          value={forgotForm.otp}
                          onChange={(e) => setForgotForm((f) => ({ ...f, otp: e.target.value.replace(/\D/g, '') }))}
                        />
                      </motion.div>
                      <button
                        type="button"
                        className="field__aux-link"
                        onClick={requestForgotCode}
                        disabled={forgotSubmitting}
                      >
                        Resend code
                      </button>
                    </>
                  )}

                  <motion.div variants={item} className="auth-card__actions">
                    <button
                      type="button"
                      className="btn-secondary"
                      onClick={() => {
                        if (!forgotDone && forgotStep === 'code') {
                          // Back to the passwords rather than out of the flow: the
                          // code stays valid, so a mistyped new password does not
                          // cost another message.
                          setForgotStep('details');
                          setForgotError('');
                          return;
                        }
                        closeForgot();
                      }}
                      disabled={forgotSubmitting}
                    >
                      {forgotDone ? 'Back to sign in' : forgotStep === 'code' ? 'Back' : 'Cancel'}
                    </button>
                    {!forgotDone && (
                      <button className="btn-primary" type="submit" disabled={forgotSubmitting}>
                        {forgotSubmitting && <span className="lg__spin" aria-hidden="true" />}
                        {forgotSubmitting
                          ? forgotStep === 'details'
                            ? 'Sending…'
                            : 'Saving…'
                          : forgotStep === 'details'
                            ? 'Send code'
                            : 'Verify & reset'}
                      </button>
                    )}
                  </motion.div>
                </motion.form>
              )}
            </AnimatePresence>
          </motion.div>
        </main>

        <motion.footer
          className="lg__foot"
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          transition={{ delay: 0.9, duration: 0.6 }}
        >
          <span>Trouble signing in? Contact your property owner or admin.</span>
          <Link to="/privacy">Privacy policy</Link>
        </motion.footer>
      </div>
    </MotionConfig>
  );
}
